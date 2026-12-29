---
name: cloud-play
description: Unit-test, play and edit this project's places without Roblox Studio, through r-interface. Use in a Claude Code cloud session or on any machine without Studio, when the specs have to run, when a change has to be seen booting, clicked through or photographed, or when a place has to be edited with the same tools as Roblox Studio's MCP server.
---

# Playing the game without Roblox Studio

[r-interface](https://github.com/Anime-Vanguards/r-interface) runs the server and one client of a built place on an
emulated engine. **It is not Roblox.** Use it to find out that something is broken. For anything that shows, plays or
is generated, the last word is Studio's: where a Studio is at hand follow
[studio-check](../studio-check/SKILL.md), where none is, say that it wasn't checked in Studio.

## Setting up

A Claude Code cloud session runs `scripts/cloud/setup.sh` as it starts. Its last line is `ready: ..`, or a `FAILED: ..`
line for every step that didn't work, with what is missing without it. Another disposable Linux machine:
`CLOUD_MACHINE=true sh scripts/cloud/setup.sh`. Never run it in a checkout somebody works in: it writes `Packages/` and
`Generated/`. On Windows and macOS `rokit install` is all there is to do.

The network settings of the cloud environment have to allow these hosts. Only its owner can change them:

| Host | Without it |
| --- | --- |
| `api.wally.run` | nothing can be built |
| `clientsettingscdn.roblox.com`, `setup.rbxcdn.com` | no Roblox fonts, sounds and player scripts: a character can't be walked |
| `assetdelivery.roblox.com`, `*.rbxcdn.com` | no uploaded meshes and unions |

## Specs

```sh
node scripts/cloud/test.mjs                      # every place of deploy.yml
node scripts/cloud/test.mjs game game/lobby      # some of them, a universe on its own is its root
node scripts/cloud/test.mjs --source HEAD game   # a commit in place of the working tree
```

It builds each place with `TESTS_ENABLED=true` in a copy outside the repo and boots it. It exits with 0 only when every
place ran at least one spec, none failed, and the server came up after them.

## Playing and editing

Build a place into a scratch folder `<W>` outside the repo:

```sh
sh .claude/skills/studio-check/scripts/build-place.sh WORK <W>/snap <W>/game-root.rbxl game root
```

`.mcp.json` starts the server `r-interface`. Its tools have the names and arguments of Roblox Studio's MCP server
(`mcp__r-interface__open_place`, ..):

1. `open_place` with the `.rbxl`. Pass the `studio_id` it answers to every other tool.
2. Edit: `multi_edit` for scripts, `execute_luau` with `datamodel_type: "Edit"` for anything else. Look with
   `search_game_tree`, `inspect_instance`, `script_read`, `script_grep`, `script_search`.
3. `start_stop_play` with `is_start: true` plays the place with every edit in it.
4. Drive it with `user_mouse_input`, `user_keyboard_input`, `character_navigation`, `execute_luau`.
5. Look with `screen_capture` and `get_console_output`.
6. `start_stop_play` with `is_start: false`, change something, play again.

An edit changes the place, not the repo. What is meant to stay goes into `src/` as well. `save_place` and `close_place`
write the edits into the `.rbxl`.

### Where it differs from Studio

- The game's clock stands still between two calls, apart from up to 2 s it catches up at the start of each.
  `task.wait(5)` in `execute_luau`, or a `wait` action, is how time passes.
- Code run in `Client` or `Server` shares the module cache of the game: `require` answers the module that is running,
  not a fresh copy as in Studio.
- `script_read` on a running play answers the source it was started from.
- Saves are kept in memory, there is one player, and nothing reaches Roblox's services. `[not emulated]` in the output
  names what the engine doesn't have.
- Frame rate, lighting and physics are close to Roblox's, not the same. Don't measure them here.

## Assets

A play reads every picture, sound and animation that has a file in `asset/` from there, new ones included, with no key
and no upload. This is done to a copy, the place you opened keeps its ids. Meshes and unions are only there as uploads:
the public ones are downloaded where Roblox can be reached, `screen_capture` says how many of the rest are missing.

## Rules

- Nothing here publishes or uploads. Keep it that way.
- Say in your report that you checked with r-interface, what you saw, and what is left for Studio.
