# PZ Test Pilot

Automated in-game testing toolkit for Project Zomboid mods.

## Architecture

Two layers communicating via JSON files:

1. **Lua Harness Mod** (`harness/`) — runs inside PZ, polls `~/Zomboid/Lua/TestPilot/command.json`, executes actions, writes `result.json`
2. **Python Scripts** (`scripts/`) — thin CLI wrappers that write commands and read results

IPC directory: `C:/Users/roban/Zomboid/Lua/TestPilot/`

## Key Technical Constraints

- PZ's Lua VM (Kahlua) has NO `io.*` or `os.*` — use `getFileWriter()`/`getFileReader()`
- File I/O is sandboxed to `~/Zomboid/Lua/`
- No file delete from Lua — overwrite-with-empty as soft delete
- Sentinel `.ready` files signal that a write is complete
- Python handles real file deletion via `os.remove()`
- `loadstring()` works — confirmed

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

- `harness/media/lua/shared/TestPilot/` — Core modules (FileIO, Json, Log, CommandRouter, Core, Registry)
- `harness/media/lua/client/TestPilot/` — Command handlers (CmdInventory, CmdWorld, CmdGameState, CmdMod) + Init
- `scripts/` — Python CLI tools (_ipc.py, config.py, cmd.py)
