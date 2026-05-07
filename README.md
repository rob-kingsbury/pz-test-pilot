# PZ Test Pilot

Automated in-game testing toolkit for Project Zomboid mods, driven by Claude Code.

## What It Is

A Lua harness mod + Python utility scripts that let Claude Code launch PZ, send commands into the running game, read results back, and take screenshots — all through normal shell commands and file reads. No API calls, no MCP server, no extra infrastructure.

Claude Code is the orchestrator. This project just gives it hands inside PZ.

## Status

**Pre-development** — See [ARCHITECTURE.md](ARCHITECTURE.md) for full design.

## How It Works

```bash
# Claude Code runs these directly:

# 1. Sync mod files + launch PZ
python scripts/launch.py --mod Deadwire --spawn 10800,9800

# 2. Send commands into the running game
python scripts/cmd.py spawn_item Base.Hammer
python scripts/cmd.py spawn_item Base.Deadwire_TinCanTripLineKit
python scripts/cmd.py place_wire tin_can_tripline 10802 9800 0

# 3. Read results back
python scripts/cmd.py query has_item Base.Deadwire_TinCanTripLineKit
python scripts/cmd.py query get_tile 10802 9800 0

# 4. Take screenshots (Claude Code can view the PNG)
python scripts/screenshot.py
python scripts/screenshot.py --region 10802,9800,128

# 5. Check for errors
python scripts/cmd.py query get_log --filter "[Deadwire]"

# 6. Run a batch test suite
python scripts/suite.py suites/deadwire-sprint3.json

# 7. Shut down
python scripts/shutdown.py
```

Claude Code reads the JSON results, views the screenshots, and decides what to do next. No tokens burned on API calls — it's all local file I/O.

## Architecture

Two layers, both mod-agnostic:

1. **Lua Harness Mod** — Runs inside PZ. Polls for command files, executes actions, writes results.
2. **Python Scripts** — Thin wrappers Claude Code calls via shell. Handle launch, IPC, screenshots, navigation.

See [ARCHITECTURE.md](ARCHITECTURE.md) for full details.
