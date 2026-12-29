---
name: studio-check
description: Build a place of this project and drive it in Roblox Studio through the Studio MCP. Use when a change has to be seen running (boot lines, a menu, gameplay), or before saying anything "works" that only an engine can show.
---

# Checking the game in Roblox Studio

You verify a change by building a place of `deploy.yml` OUTSIDE the repo, opening that file in a NEW Studio window, and
driving it through the Studio MCP (`mcp__Roblox_Studio__*`).

Everything here runs from the repo root in Git Bash unless it says PowerShell. `<W>` is a scratch directory of your own
outside the repo (your session's scratchpad); `<SK>` is this folder, `.claude/skills/studio-check`.

## Hard rules

- **Never touch a Studio window you did not open.** The owner works on this machine with Studio windows of their own.
  Never run code in them, never Play them, never close them. `list_roblox_studios` shows all of them: pick yours by the
  place file's name, and check it.
- **Never send OS-level input** (no SendKeys, no mouse_event, no window focus, no waking a sleeping display). The MCP's
  own `user_mouse_input` / `user_keyboard_input` inside YOUR window are fine.
- **Never save, never publish.** Not from Studio (`save_place` is off limits), not from a terminal
  (`scripts/cd/publish.lune.luau` only ever with `DRY_RUN=true`). Close your window by stopping its process: that
  saves nothing.
- **Never switch the repo's generated files** (`Generated/BUILD_CONFIG.luau`, `default.project.json`,
  `sourcemap.json`) to another place or flag: the owner's `rojo serve` reads them. Build in a snapshot.
- Never read or print `.env`. Never run `asphalt` with a help or verbose flag (it prints its key).
- Always stop Play and close your window when you are done. Only one agent drives Studio at a time.

## 1. Build a place without disturbing the working tree

```sh
# <source> is a commit (HEAD, a hash) or WORK (the working tree, uncommitted edits included)
sh <SK>/scripts/build-place.sh WORK <W>/snap <W>/places/<you>-game-root.rbxl game root
lune run scripts/ci/check-place.lune.luau <W>/places/<you>-game-root.rbxl   # has to end in "nothing wrong"
```

- `Packages/`, `DevPackages/` and the generated modules come from the repo as they lie, so `sh scripts/build/init.sh`
  has to have run there once.
- Extra `NAME=value` pairs are build variables on top of the place's own: `TESTS_ENABLED=true` has the server run its
  specs before it starts and print `[test] N passed, M failed`.
- One snapshot directory per agent.

## 2. Open it in a NEW Studio window, find it, picture it, close it

PowerShell (the scripts keep their state in the folder of the place unless `-State` says otherwise):

```powershell
powershell -File <SK>/scripts/open.ps1 -Place <W>\places\<you>-game-root.rbxl      # prints  new: <pid>
powershell -File <SK>/scripts/window.ps1 -Id <pid> -State <W>\places -Out <W>\captures\a.png
powershell -File <SK>/scripts/close.ps1 -Id <pid> -State <W>\places
```

- `close.ps1` and `window.ps1` refuse any window that `open.ps1` didn't open or whose title no longer names the place.
  Give every place you build a file name of its own: the name is how the window is told apart.
- Then `mcp__Roblox_Studio__list_roblox_studios`: your window is the entry whose name is the place's file name. Pass
  its `id` as `studio_id` to every MCP call. If two entries carry the name, stop and work out which is yours.
- `screen_capture` shows the 3D view and the game's own GUI but **not the engine's UI** (top bar, player list, hotbar,
  chat). `window.ps1` pictures the whole window without input or focus.
- A new window may come up with Studio's **device simulator** on. Turn it off in YOUR window, in Edit mode:
  `game:GetService("StudioDeviceSimulatorService"):StopSimulationAsync()`.
- **A sleeping display or a minimized window draws no frames**: tweens stand still, the MCP's input reaches nothing,
  `screen_capture` times out. Do not wake it, say what was not seen.
- `execute_luau` takes `datamodel_type`: `Edit`, `Server` or `Client` (the last two only while playing). Code run that
  way gets **its own copy of every ModuleScript**: `require(SomeService)` there is an uninitialised twin, never the
  running service.

What a boot has to print (`get_console_output`): `[boot] server ok` and `[boot] client ok`.
