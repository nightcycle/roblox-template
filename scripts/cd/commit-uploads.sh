#!/bin/sh
# commits the ids an upload of the assets got (scripts/build/sync.sh with UPLOAD_ASSETS=true), which asphalt keeps in
# asphalt.lock.toml, + pushes them to the branch the workflow was started on. run by .github/workflows/upload-assets.yml.
# without those ids a locked build (the ci + cd pipelines) takes the assets for ones that aren't up
set -e
: "${BRANCH:=$GITHUB_REF_NAME}"
if [ -z "$BRANCH" ]; then
	echo "no branch to push to: set BRANCH"
	exit 1
fi

LOCKFILE="asphalt.lock.toml"
if [ ! -f "$LOCKFILE" ]; then
	echo "nothing to commit: there are no assets"
	exit 0
fi
git add -- "$LOCKFILE"
if git diff --cached --quiet; then
	echo "nothing to commit: every asset was on roblox already, with its id in the lockfile"
	exit 0
fi
git diff --cached --stat

# the commit is the workflow's, whoever started it
export GIT_AUTHOR_NAME="github-actions[bot]"
export GIT_AUTHOR_EMAIL="41898282+github-actions[bot]@users.noreply.github.com"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME"
export GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
git commit -q -m "Upload the assets that weren't on Roblox yet" -m "By the upload assets workflow: the ids of what went up."

# the ids only exist in this commit: when it can't be pushed they're printed, so what went up isn't uploaded again
COMMIT="$(git rev-parse HEAD)"
give_up() {
	echo "$1. the ids of what went up are in the lockfile below, commit it by hand:"
	git show "$COMMIT" -- "$LOCKFILE"
	exit 1
}
# the branch may have moved on while the assets went up. the build leaves other files changed, which stay as they are
git fetch -q origin "$BRANCH" || give_up "couldn't fetch $BRANCH"
git rebase -q --autostash FETCH_HEAD || give_up "the commit doesn't go on top of what $BRANCH has now"
git push -q origin "HEAD:refs/heads/$BRANCH" || give_up "couldn't push to $BRANCH"
echo "pushed to $BRANCH:"
git log -1 --format="%h %s"
