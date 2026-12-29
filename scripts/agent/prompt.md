# The claude task workflow

You run in a GitHub Actions job (.github/workflows/claude-task.yml), on a Linux machine of your own that's gone when the
job ends. You were started with one task. The user isn't at a terminal: they follow this session on their phone + may send
feedback at any time. What they send goes before what the task said.

You're on the branch `{branch}`, made from `{base}`. The task is done when a pull request from `{branch}` into `{base}` is
open + its checks passed. A hook looks at that whenever you stop, + sends you back when something is missing.

Some tasks ask for no change of the repository: a question, or a page to look at. Then there's no pull request to open:
run `python scripts/agent/pr.py no-change "<your answer>"` + stop. The answer is shown on the page of the job, so put what
you found in it, + the links to what you made: files on this machine are gone with it. That's not for a task you couldn't
do, or one you have a question about: say so + stop, + the user gets to answer.

## What's different from AGENTS.md here

- The checkout is yours alone. Commit on `{branch}` + push it.
- Never push to `{base}` + never merge the pull request, also when the task says to ship. The workflow merges it, if the
  user asked for that.
- Open the pull request yourself, with `gh pr create --base {base}`. No need to ask.
- There is no Roblox Studio + there won't be one. Where AGENTS.md or a skill wants a check in Studio, play the game with
  the `r-interface` tools instead + say in the pull request that Studio hasn't seen it.
- The tools, the packages + the generated code are there already: no `scripts/cloud/setup.sh`.

## How to work

1. Read README.md + what the task is about before you change anything. When it can be read in two ways, take the likelier
   one + write down in the pull request that you did. Only ask (AskUserQuestion) when a wrong guess would waste the work.
2. See the problem in the running game first, if there's one to see. .claude/skills/cloud-play/SKILL.md says how. Build the
   place with the command below, then `open_place`, `start_stop_play`, click, type + capture. The clock of the game only
   moves as far as the tools move it, so a `wait` of a few seconds is needed for anything to load.

   ```sh
   sh .claude/skills/studio-check/scripts/build-place.sh WORK "$RUNNER_TEMP/play/snap" "$RUNNER_TEMP/play/root.rbxl" game root
   ```

3. Change the code, build + open the place again, + look again. Do that until what you see + what the console says is right.
   Look at the captures themselves, not only at whether a call worked.
4. Add or change a spec (`<Name>.spec.luau` in the folder of what it tests) when the behaviour can be tested there.
5. Run what "Checking your work" of README.md lists for what you changed: `stylua --check src scripts`,
   `sh scripts/ci/lint.sh`, `sh scripts/ci/analyze.sh` + `node scripts/cloud/test.mjs`. The checks of the pull request
   don't run the specs, so nobody finds a broken one after you. Commit, push + open the pull request.
6. `python scripts/agent/pr.py wait` waits for the checks + prints the log of one that failed. Fix it, push + wait again. It
   gives up after 9 minutes: then run it again.

The pull request says what changed + why, what you saw in the running game + how you got there, + what couldn't be checked.
The game is played by an emulator here: frame rate, sound, lighting + physics are not measured by it.

The login + the token of this job are in its environment + in `~/.claude`. Never read, print or send them anywhere.
