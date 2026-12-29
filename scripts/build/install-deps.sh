#!/bin/sh
set -e

# I prefer using env variables over args as it allows for cleaner reuse in workflows
: "${PROJECT:=default.project.json}"
: "${SOURCEMAP:=sourcemap.json}"

# on GitHub the workflow has them installed by then (setup-rokit): asked again, rokit would wait for somebody to trust
# each of them
if [ "${CI:-}" != "true" ]; then
	echo "installing rokit tooling"
	rokit install
fi

echo "installing wally packages"
wally install
# wally only makes the folders it has packages for, the project names both
mkdir -p Packages DevPackages

# a fresh checkout has no project + no generated code yet, the sourcemap takes both
if [ ! -f "$PROJECT" ]; then
	lune run scripts/build/config.lune.luau
	sh scripts/build/code-gen.sh
fi
sh scripts/sourcemap.sh
echo "extracting wally package types"
wally-package-types "Packages" --sourcemap "$SOURCEMAP"
wally-package-types "DevPackages" --sourcemap "$SOURCEMAP"
