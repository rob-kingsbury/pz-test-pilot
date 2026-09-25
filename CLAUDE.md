# PZ Test Pilot

Automated in-game testing toolkit for Project Zomboid mods.

## Architecture

Two layers communicating via JSON-encoded **`.txt`** files (see the extension note below):

1. **Lua Harness Mod** (`harness/`) — runs inside PZ, polls `~/Zomboid/Lua/TestPilot/command.txt`, executes actions, writes `result.txt`
2. **Python Scripts** (`scripts/`) — thin CLI wrappers that write commands and read results

IPC directory: `C:/Users/roban/Zomboid/Lua/TestPilot/`

## Key Technical Constraints

- PZ's Lua VM (Kahlua) has NO `io.*` or `os.*` — use `getFileWriter()`/`getFileReader()`
- **`getFileWriter` only opens a fixed extension whitelist.** `LuaManager.ALLOWED_FILE_EXTENSIONS` on
  42.20.3 is `Set.of("ini", "cfg", "txt", "log", "json")`. Anything else returns nil rather than
  throwing. `.json` was blocked in 42.20.0 and restored in 42.20.1, but **the IPC files stay `.txt`** —
  do not "fix" them back, the rename bought nothing and would only re-expose us if TIS narrows it again
- File I/O is sandboxed to `~/Zomboid/Lua/`
- No file delete from Lua — overwrite-with-empty as soft delete
- Sentinel files signal that a write is complete, named `<stem>_ready.txt` (so `result.txt` pairs with
  `result_ready.txt`). Not `<name>.ready` — that would be judged on the `.ready` extension and rejected.
  `_ipc.ready_path_for` and `FileIO.readyPathFor` must stay in lockstep
- Python handles real file deletion via `os.remove()`
- **`loadstring()` depends on the build.** Removed in 42.20.4 stable (security hotfix), back in 42.21
  unstable: Unbreaker's `smoke_probe.py` ran inline through `run_lua` on 42.21.0 on 2026-09-25. Where it
  is gone, `Registry.hasLoadstring()` is false and `run_lua` throws "loadstring unavailable". Check the
  build (`version=` in `console.txt`) before assuming either way; an earlier "works — confirmed" here
  cost a live session in Deadwire #25. Without it, `call_function` is no substitute: it cannot
  pass live objects (player, grid squares) across the JSON boundary, and `cmd.py` cannot send a real
  JSON array through `args=` either — it sends the literal string and the Lua side throws a
  ClassCastException. Call `_ipc.send_command` from a short Python script when `args` must be a list.
  **The only way to add callable behaviour that touches live objects is a handler baked into this mod**,
  and a new one needs a full PZ relaunch to register: `Init.lua`'s requires run once at process boot,
  not on load-save
- `teleport` is broken on this build: `setLx`/`setLy`/`setLz` do not exist on `IsoPlayer`, so it throws
  "Object tried to call nil". Walk the player manually

## Usage

```bash
# Send a command to the running game
python scripts/cmd.py get_status
python scripts/cmd.py spawn_item Base.Hammer
python scripts/cmd.py run_lua "return getPlayer():getX()"
python scripts/cmd.py get_tile 10802 9800 0

# Check config
python scripts/config.py --check
```

## Config

`pz-test-pilot.json` in project root. Key fields:
- `testpilot_dir`: IPC directory path (must match Lua sandbox path)
- `mods`: map of mod name → source path for sync
- `poll_interval_ms`, `command_timeout_s`: IPC timing

## File Layout

- `harness/42/media/lua/shared/TestPilot/` — Core modules (FileIO, Json, Log, CommandRouter, Core, Registry, Spike)
- `harness/42/media/lua/client/TestPilot/` — Command handlers (CmdInventory, CmdWorld, CmdGameState, CmdMod) + Init
- `harness/42/media/lua/server/TestPilot/` — ServerInit
- `harness/common/`, `harness/mod.info` — B42 needs both a root `mod.info` and `42/mod.info`
- `scripts/` — Python CLI tools (_ipc.py, config.py, cmd.py)
