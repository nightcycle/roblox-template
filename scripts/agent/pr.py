#!/usr/bin/env python3
"""What the claude task workflow knows about its pull request: whether the work is done, + the merge.

python scripts/agent/pr.py wait      waits for the checks of the pull request, prints what failed (up to 9 minutes a call)
python scripts/agent/pr.py merge     merges it, if there's nothing left to do on it
python scripts/agent/pr.py no-change "<answer>"    the task needs no change of the repository, so no pull request either
python scripts/agent/pr.py hook      what claude's hooks run (scripts/agent/settings.json), it reads the event from stdin

It asks for the runs of a commit, not for the checks of a pull request: a fine-grained token can't read checks.
"""

import json
import os
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
# what the hooks tell the supervisor (run.py): a file called done, or waiting, for as long as that's what claude is
STATE = os.path.join(ROOT, ".cache", "agent")
# what claude answered to a task that needs no change
ANSWER = os.path.join(STATE, "answer")
# the branch the workflow was started from
BASE = os.environ.get("GITHUB_REF_NAME") or "main"
# a command of claude's may take 10 minutes at the most
WAIT_SECONDS, POLL_SECONDS = 9 * 60, 15
# how often claude is sent back for the same reason before it's let go to wait for the user
MOST_PUSHES = 3
GOOD = ("success", "skipped", "neutral")
LOG_LINES = 120


class Failed(Exception):
    """a command that didn't work, with what it said"""


def run(*command):
    done = subprocess.run(command, cwd=ROOT, capture_output=True, encoding="utf-8", errors="replace")
    if done.returncode != 0:
        raise Failed(f"{' '.join(command[:4])}: {done.stderr.strip() or done.stdout.strip()}")
    return done.stdout.strip()


def pull_request():
    """the pull request of the branch that's checked out, None if there is none"""
    branch = run("git", "branch", "--show-current")
    fields = "number,url,state,headRefOid,headRefName,baseRefName,mergeable"
    found = json.loads(run("gh", "pr", "list", "--head", branch, "--state", "all", "--json", fields, "--limit", "1"))
    return found[0] if found else None


def runs_of(commit):
    """the last run of each workflow for a commit, a push + a pull request count as two"""
    fields = "databaseId,workflowName,event,status,conclusion,url"
    last = {}
    for one in json.loads(run("gh", "run", "list", "--commit", commit, "--limit", "50", "--json", fields)):
        key = (one["workflowName"], one["event"])
        if key not in last or one["databaseId"] > last[key]["databaseId"]:
            last[key] = one
    return list(last.values())


def has_commits():
    return run("git", "rev-list", "--count", f"origin/{BASE}..HEAD") != "0"


def answer():
    """the answer to a task that needs no change, None if there's none or if something was committed after all"""
    if not os.path.exists(ANSWER) or has_commits():
        return None
    with open(ANSWER, encoding="utf-8") as file:
        return file.read()


def left_to_do():
    """why the work isn't done yet: the kind of reason + the words for it. None when there's nothing left"""
    found = pull_request()
    # it was merged or closed by hand: whoever did that has seen it
    if found and found["state"] != "OPEN":
        return None
    changed = run("git", "status", "--porcelain")
    if changed:
        return "work", f"there are changes that aren't committed:\n{changed[:1500]}"
    if not found:
        if answer():
            return None
        return "work", (
            "there's no pull request for this branch yet. Only if the task asks for no change of the repository, a question "
            'or a page for one: `python scripts/agent/pr.py no-change "<your answer>"`'
        )
    head = run("git", "rev-parse", "HEAD")
    if found["headRefOid"] != head:
        if run("git", "rev-parse", f"origin/{found['headRefName']}") != head:
            return "work", f"{found['url']} doesn't have your last commit: push it"
        # GitHub takes a moment to show a push
        return "pending", f"{found['url']} doesn't show your last push yet: `python scripts/agent/pr.py wait`"
    if found["mergeable"] == "CONFLICTING":
        return "work", f"{found['url']} conflicts with {found['baseRefName']}: merge origin/{found['baseRefName']} into it"
    runs = runs_of(found["headRefOid"])
    failed = [one for one in runs if one["status"] == "completed" and one["conclusion"] not in GOOD]
    if failed:
        names = "\n".join(f"{one['workflowName']} ({one['event']}) {one['conclusion']}: {one['url']}" for one in failed)
        return "failed", f"checks of {found['url']} failed, see why with `python scripts/agent/pr.py wait` + fix it:\n{names}"
    if not runs or any(one["status"] != "completed" for one in runs):
        return "pending", f"the checks of {found['url']} aren't through yet: `python scripts/agent/pr.py wait`"
    return None


def print_failures():
    for one in runs_of(pull_request()["headRefOid"]):
        if one["status"] != "completed" or one["conclusion"] in GOOD:
            continue
        jobs = json.loads(run("gh", "api", f"repos/{{owner}}/{{repo}}/actions/runs/{one['databaseId']}/jobs"))["jobs"]
        for job in jobs:
            if job["conclusion"] not in GOOD:
                log = run("gh", "api", f"repos/{{owner}}/{{repo}}/actions/jobs/{job['id']}/logs")
                print(f"\n--- the end of the log of {one['workflowName']} / {job['name']}")
                print("\n".join(log.lstrip("\ufeff").splitlines()[-LOG_LINES:]))


def wait():
    until = time.time() + WAIT_SECONDS
    while True:
        left = left_to_do()
        if left is None:
            print("nothing left to do")
            return
        if left[0] != "pending" or time.time() > until:
            break
        time.sleep(POLL_SECONDS)
    print(left[1])
    if left[0] == "failed":
        print_failures()
    if left[0] != "pending":
        sys.exit(1)


def merge():
    left = left_to_do()
    if left:
        sys.exit(f"not merged: {left[1]}")
    found = pull_request()
    if found["state"] != "OPEN":
        print(f"{found['url']} is {found['state'].lower()} already")
        return
    # only what the checks passed on is merged
    run("gh", "pr", "merge", str(found["number"]), "--merge", "--match-head-commit", found["headRefOid"])
    run("gh", "api", "-X", "DELETE", f"repos/{{owner}}/{{repo}}/git/refs/heads/{found['headRefName']}")
    print(f"merged {found['url']} into {found['baseRefName']}")


def no_change(text):
    if run("git", "status", "--porcelain") or has_commits():
        sys.exit("there are changes on this branch: open a pull request with them, or take them back if they aren't needed")
    os.makedirs(STATE, exist_ok=True)
    with open(ANSWER, "w", encoding="utf-8") as file:
        file.write(text)
    print("noted: there's no pull request to open. tell the user the same + stop")


def mark(name, text=""):
    """done or waiting, or neither while claude works. done has the answer in it if there's no pull request"""
    os.makedirs(STATE, exist_ok=True)
    for other in ("done", "waiting"):
        path = os.path.join(STATE, other)
        if other == name:
            with open(path, "w", encoding="utf-8") as file:
                file.write(text)
        elif os.path.exists(path):
            os.remove(path)


def pushes(reason):
    """how often claude has been sent back for this reason in a row, this time included"""
    path, before = os.path.join(STATE, "pushes.json"), {}
    if os.path.exists(path):
        with open(path, encoding="utf-8") as file:
            before = json.load(file)
    count = before.get("count", 0) + 1 if before.get("reason") == reason else 1
    os.makedirs(STATE, exist_ok=True)
    with open(path, "w", encoding="utf-8") as file:
        json.dump({"reason": reason, "count": count}, file)
    return count


def hook():
    event = json.load(sys.stdin)["hook_event_name"]
    if event == "UserPromptSubmit":
        mark(None)
        pushes(None)
        # it was the answer to what was asked before
        if os.path.exists(ANSWER):
            os.remove(ANSWER)
        return
    # a turn that ended on an error, a usage limit for one: only the user can start the next one
    if event != "Stop":
        mark("waiting")
        return
    said = None
    try:
        left = left_to_do()
        said = answer()
    except Failed as problem:
        left = "work", f"couldn't look at the pull request: {problem}"
    if left is None:
        mark("done", said or "")
        return
    if pushes(left[1]) > MOST_PUSHES:
        mark("waiting")
        return
    reason = f"The task isn't done: {left[1]}\nIf only the user can get you any further, tell them what you need + stop again."
    print(json.dumps({"decision": "block", "reason": reason}))


COMMANDS = {"wait": wait, "merge": merge, "hook": hook, "no-change": no_change}

if __name__ == "__main__":
    name, texts = (sys.argv[1:2] or [""])[0], sys.argv[2:]
    if name not in COMMANDS or len(texts) != (name == "no-change") or not all(text.strip() for text in texts):
        sys.exit(__doc__)
    # a log has more than what the terminal of a windows machine can write
    sys.stdout.reconfigure(encoding="utf-8")
    try:
        COMMANDS[name](*texts)
    except Failed as failure:
        sys.exit(str(failure))
