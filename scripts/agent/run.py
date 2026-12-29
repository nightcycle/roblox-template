#!/usr/bin/env python3
"""Runs claude on the task of the claude task workflow, from its login to the moment there's nothing left to do.

usage: python scripts/agent/run.py <base branch> <new branch> [--model opus] [--effort default] [--auto-merge]
CLAUDE_TASK    what's to be done
CLAUDE_LOGIN   the login scripts/agent/login.sh made. it works once: the one that replaces it is saved as the secret again
GH_TOKEN       pushes, opens the pull request + saves the secret

claude runs as it does in a terminal (in tmux, a session on a phone needs an interactive one) with remote control on.
its hooks (pr.py) say when it's done or stuck. this waits for that, + prints what claude does into the log of the job.
"""

import argparse
import glob
import json
import os
import re
import shlex
import subprocess
import time
import uuid

from pr import ROOT, STATE

HERE = "scripts/agent"
CREDENTIALS = os.path.expanduser("~/.claude/.credentials.json")
CONFIG = os.path.expanduser("~/.claude.json")
SECRET = "CLAUDE_LOGIN"
TMUX = "claude"
MINUTE = 60
# how long the session stays open for feedback once it's done, when nothing is merged by itself
LINGER = 10 * MINUTE
# how long it waits for the user when it's stuck, + how long it takes to start at the most
PATIENCE, STARTUP = 60 * MINUTE, 3 * MINUTE
# a job of GitHub's is stopped after 6 hours: this ends before, with time to save what there is
DEADLINE = 330 * MINUTE


def say(text):
    # a line that starts with :: is a command to GitHub: nothing claude writes may be one
    for line in text.splitlines():
        print(f"| {line}", flush=True)


def tmux(*arguments):
    return subprocess.run(["tmux", *arguments], capture_output=True, encoding="utf-8", errors="replace").stdout


class Login:
    """the login of the job, kept in the secret it came from: every use of it makes a new one"""

    def __init__(self):
        self.saved = json.loads(os.environ.pop(SECRET))
        # before it's used up: if the token can't write secrets, the login would be lost with this job
        problem = self.save(self.saved)
        if problem:
            raise SystemExit(f"couldn't save the login, AGENT_GITHUB_TOKEN has to write secrets: {problem}")

    @staticmethod
    def save(login):
        """what went wrong, None if nothing did"""
        for name in ("refreshToken", "accessToken"):
            if login.get(name):
                print(f"::add-mask::{login[name]}", flush=True)
        body = json.dumps({"refreshToken": login["refreshToken"], "scopes": login["scopes"]})
        done = subprocess.run(["gh", "secret", "set", SECRET], input=body, encoding="utf-8", capture_output=True, cwd=ROOT)
        return done.stderr.strip() if done.returncode != 0 else None

    def use(self):
        env = {**os.environ, "CLAUDE_CODE_OAUTH_REFRESH_TOKEN": self.saved["refreshToken"]}
        env["CLAUDE_CODE_OAUTH_SCOPES"] = " ".join(self.saved["scopes"])
        if subprocess.run(["claude", "auth", "login"], env=env).returncode != 0:
            raise SystemExit("claude couldn't sign in: the login ran out or was used elsewhere. run scripts/agent/login.sh")
        used = self.saved
        self.keep()
        if self.saved is used:
            print("::warning::the renewed login wasn't saved yet. if this job ends so, run scripts/agent/login.sh", flush=True)

    def keep(self):
        try:
            with open(CREDENTIALS, encoding="utf-8") as file:
                now = json.load(file)["claudeAiOauth"]
        except (OSError, ValueError, KeyError):
            # it's being written, or it's gone: the next look finds out
            return
        if now.get("refreshToken") and now["refreshToken"] != self.saved["refreshToken"]:
            # when it isn't saved it's still not what's kept here, so the next look tries again
            if self.save(now) is None:
                self.saved = now


def skip_dialogs():
    """a session nobody sits at can't be asked what a first start asks: the setup, + whether the folder is trusted"""
    config = {}
    if os.path.exists(CONFIG):
        with open(CONFIG, encoding="utf-8") as file:
            config = json.load(file)
    config.update(hasCompletedOnboarding=True, remoteDialogSeen=True)
    config.setdefault("projects", {}).setdefault(ROOT, {})["hasTrustDialogAccepted"] = True
    with open(CONFIG, "w", encoding="utf-8") as file:
        json.dump(config, file)


def start(base, branch, model, effort, task, session):
    with open(os.path.join(ROOT, HERE, "prompt.md"), encoding="utf-8") as file:
        rules = file.read().replace("{base}", base).replace("{branch}", branch)
    title = " ".join(task.split())[:50]
    project = os.environ.get("GITHUB_REPOSITORY", ROOT).replace("\\", "/").split("/")[-1]
    command = ["claude", "--session-id", session, "--permission-mode", "auto", "--model", model]
    # left out, it's what the model has by itself
    if effort != "default":
        command += ["--effort", effort]
    # strict leaves .mcp.json out: it names a studio there isn't, + claude asks before it uses a server from there
    command += ["--settings", f"{HERE}/settings.json", "--mcp-config", f"{HERE}/mcp.json", "--strict-mcp-config"]
    command += ["--append-system-prompt", rules, "--remote-control", f"{project}: {title}", task]
    # in a file, so that nothing in the task means anything to tmux
    path = os.path.join(STATE, "start.sh")
    with open(path, "w", encoding="utf-8") as file:
        file.write(f"exec {shlex.join(command)}\n")
    tmux("new-session", "-d", "-s", TMUX, "-x", "200", "-y", "60", "-c", ROOT, "sh", path, ";", "set", "remain-on-exit", "on")


class Transcript:
    """what claude says + does, read from the file it keeps of the session"""

    def __init__(self, session):
        self.pattern = os.path.expanduser(f"~/.claude/projects/*/{session}.jsonl")
        self.file = None

    def follow(self):
        if self.file is None:
            found = glob.glob(self.pattern)
            if not found:
                return False
            self.file = open(found[0], encoding="utf-8")
        while True:
            at = self.file.tell()
            line = self.file.readline()
            if not line.endswith("\n"):
                # the rest of it isn't written yet
                self.file.seek(at)
                return True
            entry = json.loads(line)
            content = (entry.get("message") or {}).get("content")
            if entry.get("type") == "user" and isinstance(content, str):
                say(f"USER: {content}")
            if entry.get("type") != "assistant" or not isinstance(content, list):
                continue
            for part in content:
                if part["type"] == "text":
                    say(part["text"])
                elif part["type"] == "tool_use":
                    say(f"  > {part['name']} {json.dumps(part['input'])[:200]}")


def link_to(screen):
    found = re.search(r"https://claude\.ai/code/[\w-]+", screen)
    return found and found.group(0)


def announce(link):
    print(f"::notice title=Follow it::{link}", flush=True)
    with open(os.environ.get("GITHUB_STEP_SUMMARY", os.devnull), "a", encoding="utf-8") as summary:
        summary.write(f"[Follow the session + give feedback]({link}), or open it under Code in the Claude app.\n")


def age(name):
    path = os.path.join(STATE, name)
    return time.time() - os.path.getmtime(path) if os.path.exists(path) else -1


def watch(login, transcript, linger):
    """until claude is done. what's returned is why it ended without being done, None if it was"""
    began, link, warned = time.time(), None, False
    while True:
        time.sleep(5)
        login.keep()
        started = transcript.follow()
        screen = tmux("capture-pane", "-p", "-J", "-t", TMUX)
        if link is None:
            link = link_to(screen)
            if link:
                announce(link)
        if tmux("display", "-p", "-t", TMUX, "#{pane_dead}").strip() != "0":
            return f"claude ended by itself. the last of its screen:\n{screen}"
        if not started and time.time() - began > STARTUP:
            return f"claude didn't start. its screen:\n{screen}"
        if link is None and not warned and time.time() - began > STARTUP:
            # the work goes on: the session may be in the app all the same
            warned = True
            print("::warning::claude never showed the link of its remote control session", flush=True)
            say(screen)
        if age("done") >= 0 and age("done") >= linger:
            return None
        if age("waiting") > PATIENCE:
            return f"claude waited {PATIENCE // MINUTE} minutes for an answer. its screen:\n{screen}"
        if time.time() - began > DEADLINE:
            return "the job is almost at the limit of GitHub's 6 hours"


def answered():
    """what claude said if the task needed no change, empty if there's a pull request"""
    with open(os.path.join(STATE, "done"), encoding="utf-8") as file:
        return file.read()


def report(answer):
    """there's no pull request to read it in, so it goes on the page of the run. the workflow has nothing to merge"""
    line = answer.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
    print(f"::notice title=No change was needed::{line}", flush=True)
    with open(os.environ.get("GITHUB_STEP_SUMMARY", os.devnull), "a", encoding="utf-8") as summary:
        summary.write(f"\n## No change was needed\n\n{answer}\n")
    with open(os.environ.get("GITHUB_OUTPUT", os.devnull), "a", encoding="utf-8") as output:
        output.write("unchanged=true\n")


def save_unfinished(branch):
    """what there is of the work: the commits on the branch, the rest as a patch among the files of the job"""
    subprocess.run(["git", "push", "origin", branch], cwd=ROOT)
    # new files are only part of a diff once they're staged
    subprocess.run(["git", "add", "-A"], cwd=ROOT)
    patch = subprocess.run(["git", "diff", "--cached", "--binary"], cwd=ROOT, capture_output=True).stdout
    if patch:
        with open(os.path.join(STATE, "unfinished.patch"), "wb") as file:
            file.write(patch)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("base")
    parser.add_argument("branch")
    parser.add_argument("--model", default="opus")
    parser.add_argument("--effort", default="default")
    parser.add_argument("--auto-merge", action="store_true")
    options = parser.parse_args()
    task = os.environ.pop("CLAUDE_TASK")
    os.makedirs(STATE, exist_ok=True)
    subprocess.run(["git", "switch", "-c", options.branch], cwd=ROOT, check=True)
    login = Login()
    login.use()
    skip_dialogs()
    session = str(uuid.uuid4())
    start(options.base, options.branch, options.model, options.effort, task, session)
    try:
        problem = watch(login, Transcript(session), 0 if options.auto_merge else LINGER)
        # before the session is told to end, that's a prompt too
        answer = "" if problem else answered()
    finally:
        tmux("send-keys", "-t", TMUX, "/exit", "Enter")
        time.sleep(5)
        tmux("kill-server")
        login.keep()
    if problem:
        save_unfinished(options.branch)
        say(problem)
        raise SystemExit("the task isn't done, see above")
    if answer:
        report(answer)


if __name__ == "__main__":
    main()
