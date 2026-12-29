#!/bin/sh
# gets a linux machine in the cloud ready to build, play + unit-test the game with no roblox studio: the tools, a
# software vulkan driver, the packages, the generated code and what studio ships that the game draws with (fonts,
# sounds, textures + roblox's player scripts). a second run only does what's missing
#
# a claude code cloud session runs it as it starts (.claude/settings.json). anywhere else:
#   CLOUD_MACHINE=true sh scripts/cloud/setup.sh
# it writes Packages/ + Generated/ of the checkout it sits in, which is why it won't run by accident on a machine
# where somebody's rojo serve reads them. it never deletes anything
#
# hosts it needs beside github + the ubuntu mirrors: api.wally.run, clientsettingscdn.roblox.com, setup.rbxcdn.com
# a place that's played loads its uploaded assets from assetdelivery.roblox.com + *.rbxcdn.com
set -u
if [ "${CLAUDE_CODE_REMOTE:-}" != "true" ] && [ "${CLOUD_MACHINE:-}" != "true" ]; then
	echo "this sets up a disposable cloud machine, CLOUD_MACHINE=true says this is one" >&2
	exit 2
fi
if [ "$(uname -s)-$(uname -m)" != "Linux-x86_64" ]; then
	echo "only linux on x86_64 is set up here, elsewhere rokit installs the tools" >&2
	exit 2
fi
cd "$(dirname "$0")/../.." || exit 1
: "${CLOUD_TOOLS_DIR:=$HOME/.cache/roblox-template}"
BIN="$CLOUD_TOOLS_DIR/bin"
STUDIO="$CLOUD_TOOLS_DIR/studio"
LOGS="$CLOUD_TOOLS_DIR/logs"
mkdir -p "$BIN" "$LOGS"
export PATH="$BIN:$PATH"

# whatever fails is said at the end with what goes missing without it, the rest is still set up
STEPS="rojo lune wally pseudo-enum asphalt r-interface r-engine r-object vulkan studio-content packages generated"
step() {
	NAME="$1"
	shift
	echo "failed" >"$LOGS/$NAME.status"
	"$@" >"$LOGS/$NAME.log" 2>&1 && echo "ok" >"$LOGS/$NAME.status"
}

fetch() {
	curl -sSfL --retry 3 --connect-timeout 15 --max-time 240 -o "$2" "$1"
}

# rokit asks api.github.com for its releases, which a cloud session may not. the downloads themselves are open, so the
# versions are read from rokit.toml + each is fetched by its name
tool() {
	TOOL="$1"
	VERSION="$(sed -n "s/^$TOOL *= *\"[^@]*@\([^\"]*\)\".*/\1/p" rokit.toml)"
	REPO="$(sed -n "s/^$TOOL *= *\"\([^@]*\)@.*/\1/p" rokit.toml)"
	[ -n "$VERSION" ] || {
		echo "rokit.toml names no $TOOL"
		return 1
	}
	[ -x "$BIN/$TOOL" ] && [ "$(cat "$BIN/.$TOOL.version" 2>/dev/null)" = "$VERSION" ] && return 0
	FILE="$(echo "$2" | sed "s/VERSION/$VERSION/g")"
	WORK="$(mktemp -d)" || return 1
	fetch "https://github.com/$REPO/releases/download/v$VERSION/$FILE" "$WORK/$FILE" || return 1
	mkdir "$WORK/out"
	case "$FILE" in
	*.zip) unzip -qo "$WORK/$FILE" -d "$WORK/out" || return 1 ;;
	*) tar -xf "$WORK/$FILE" -C "$WORK/out" || return 1 ;;
	esac
	FOUND="$(find "$WORK/out" -type f -name "$TOOL" | head -n 1)"
	[ -n "$FOUND" ] || {
		echo "$FILE holds no $TOOL"
		return 1
	}
	install -m 755 "$FOUND" "$BIN/$TOOL" && echo "$VERSION" >"$BIN/.$TOOL.version"
}

# r-interface + r-object draw through vulkan, mesa's lavapipe is a driver that needs no graphics card
# the one of mesa 24.0 never gets done with a part as large as the ocean of a map, 25 does
vulkan() {
	dpkg --compare-versions "$(dpkg-query -Wf '${Version}' mesa-vulkan-drivers 2>/dev/null)" ge 25 && return 0
	SUDO=""
	[ "$(id -u)" = "0" ] || SUDO="sudo -n"
	$SUDO apt-get update -q || return 1
	$SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -qy --no-install-recommends \
		mesa-vulkan-drivers libvulkan1 libudev1
}

# what's git-ignored but every build needs. asphalt writes the files of asset/ where studio would have them, which
# takes no key + uploads nothing
generate() {
	mkdir -p Generated
	pseudo-enum build && ROBLOX_STUDIO_PATH="$STUDIO" asphalt sync studio
}

echo "setting up the project for the cloud in $CLOUD_TOOLS_DIR"
step rojo tool rojo rojo-VERSION-linux-x86_64.zip &
step lune tool lune lune-VERSION-linux-x86_64.zip &
step wally tool wally wally-vVERSION-linux.zip &
step pseudo-enum tool pseudo-enum pseudo-enum-linux.zip &
step asphalt tool asphalt asphalt-x86_64-unknown-linux-gnu.tar.xz &
step r-interface tool r-interface r-interface-VERSION-linux-x86_64.zip &
step r-engine tool r-engine r-engine-VERSION-linux-x86_64.zip &
step r-object tool r-object r-object-VERSION-linux-x86_64.zip &
step vulkan vulkan &
step studio-content python3 scripts/cloud/studio-content.py "$STUDIO" &
wait
step packages wally install &
step generated generate &
wait

STATUS=0
for NAME in $STEPS; do
	[ "$(cat "$LOGS/$NAME.status")" = "ok" ] && continue
	STATUS=1
	case "$NAME" in
	packages) WHY="nothing can be built. it needs api.wally.run" ;;
	studio-content) WHY="roblox's fonts, sounds + player scripts are missing. it needs clientsettingscdn.roblox.com + setup.rbxcdn.com" ;;
	vulkan) WHY="there are no screenshots, the rest works" ;;
	*) WHY="nothing can be built or played without it" ;;
	esac
	echo "FAILED: $NAME: $WHY ($LOGS/$NAME.log: $(tail -n 1 "$LOGS/$NAME.log" | cut -c 1-200))"
done
if [ "$STATUS" = "0" ]; then
	echo "ready: node scripts/cloud/test.mjs runs the specs, .claude/skills/cloud-play/SKILL.md says how to play"
else
	echo "a host that's refused has to be allowed in the network settings of the cloud environment, by its owner"
fi
exit "$STATUS"
