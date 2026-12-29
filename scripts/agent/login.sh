#!/bin/sh
# signs in to claude for the claude task workflow + saves the login as the secret CLAUDE_LOGIN of the repo. remote control
# takes nothing less than a login: the token of `claude setup-token` can't open a session on a phone.
# it's a login of its own, so the one of this machine stays as it is. the workflow renews it on every run. it has an end
# all the same, which is printed here: run this again then, or when a run says that claude couldn't sign in
# usage: sh scripts/agent/login.sh, in a terminal (it opens the browser + asks a question)
set -e
cd "$(dirname "$0")/../.."

FOLDER=$(mktemp -d)
trap 'rm -rf "$FOLDER"' EXIT
CLAUDE_CONFIG_DIR=$(cygpath -m "$FOLDER" 2>/dev/null || echo "$FOLDER")
export CLAUDE_CONFIG_DIR
# any of these would be used in place of the login
unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN CLAUDE_CODE_OAUTH_TOKEN

echo "the browser asks which claude account to use: take the one whose phone app should show the sessions"
claude auth login --claudeai
claude auth status --text

printf 'save this login as a secret of %s? [y/N] ' "$(gh repo view --json nameWithOwner --jq .nameWithOwner)"
read -r answer
if [ "$answer" != "y" ]; then
	echo "nothing was saved"
	exit 1
fi
LOGIN=$(jq -ce '.claudeAiOauth | select(.refreshToken) | {refreshToken, scopes}' "$FOLDER/.credentials.json")
printf '%s' "$LOGIN" | gh secret set CLAUDE_LOGIN
