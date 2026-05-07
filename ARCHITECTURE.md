# PZ Test Pilot — Architecture

Automated in-game testing toolkit for Project Zomboid mods, driven entirely by Claude Code.

---

## Problem

Testing PZ mods is a manual grind:

1. Edit Lua/script files
2. Launch PZ (30-60s startup)
3. Click through New Game menus
4. Wait for world load
5. Debug-cheat to set up conditions
6. Manually test (craft, place, walk, observe)
7. Check console for errors
8. Quit. Repeat.

One cycle: 2-5 minutes. A mod with 30 test cases: 60-90 minutes. Most things only get spot-tested.

**Goal:** Claude Code launches PZ, drives it via commands, reads results, views screenshots, and reports what works and what doesn't. You do final in-game verification once the core is proven.

---

## Design Philosophy

**Claude Code is the orchestrator.** It already has everything it needs:

- `bash` — run shell commands, launch processes
- File read/write — send commands, read results
- Image viewing — look at screenshots for sprites, UI, visual state

No MCP server. No API calls. No Node.js layer. Just a Lua mod that takes orders via JSON files, Python scripts that Claude Code calls through the shell, and Claude Code's own judgment to interpret results.

### Principles

1. **Mod-agnostic.** Zero knowledge of any specific mod baked into the tool.
2. **Claude Code is the brain.** It reads your mod source, decides what to test, composes commands, interprets results. The tool just gives it hands inside PZ.
3. **Zero token cost beyond Claude Code itself.** No API calls, no external services.
4. **Filesystem IPC.** Commands and results pass through JSON files. Simple, reliable.
5. **Screenshots for what Lua can't see.** Sprite rendering, UI state, visual layout — Claude Code views the PNG directly.

---

## Architecture

```
┌──────────────────────────────────────────────────────────┐
│  Claude Code                                             │
│                                                          │
│  Reads mod source → decides what to test                 │
│  Runs: python scripts/cmd.py spawn_item Base.Hammer      │
│  Reads: ~/Zomboid/TestPilot/results.json                 │
│  Views: ~/Zomboid/TestPilot/screenshots/latest.png       │
│  Interprets results → reports pass/fail                  │
└──────────────┬───────────────────────────────────────────┘
               │ Shell commands + file reads
               ▼
┌──────────────────────────────────────────────────────────┐
│  Python Scripts (thin wrappers)                          │
│                                                          │
│  scripts/launch.py    — Sync mods, launch PZ, navigate   │
│  scripts/cmd.py       — Write command JSON, poll result   │
│  scripts/screenshot.py— Capture PZ window to PNG         │
│  scripts/shutdown.py  — Kill PZ process                  │
│  scripts/suite.py     — Run batch test suite             │
└──────────────┬───────────────────────────────────────────┘
               │ Filesystem IPC (JSON files)
               ▼
┌──────────────────────────────────────────────────────────┐
│  Lua Harness Mod (runs inside PZ)                        │
│                                                          │
│  Polls ~/Zomboid/TestPilot/command.json every N ticks    │
│  Executes action (spawn, teleport, query, run_lua, etc.) │
│  Writes ~/Zomboid/TestPilot/result.json                  │
│  Writes ~/Zomboid/TestPilot/status.json (heartbeat)      │
│  Instruments sound/event APIs for capture                │
└──────────────────────────────────────────────────────────┘
```

---

## Layer 1: Lua Harness Mod

A standalone PZ mod called `TestPilot`. Knows nothing about any specific mod — just exposes PZ engine capabilities via filesystem commands.

### IPC Directory

```
~/Zomboid/TestPilot/
├── command.json         ← Written by scripts, read+deleted by harness
├── result.json          ← Written by harness, read by scripts
├── status.json          ← Heartbeat (tick count, player pos, loaded mods)
├── log.txt              ← Captured console output
└── screenshots/         ← Written by Python screenshot script
    └── latest.png
```

### Command → Result Lifecycle

1. Python script writes `command.json`
2. Harness sees it on next OnTick poll (every 5-10 ticks, ~150-300ms)
3. Harness executes, writes `result.json`, deletes `command.json`
4. Python script polls for `result.json`, reads it, deletes it, prints to stdout
5. Claude Code reads stdout

### Command Format

```json
{
  "id": "cmd_001",
  "action": "spawn_item",
  "params": {
    "item": "Base.Hammer",
    "count": 1
  }
}
```

### Result Format

```json
{
  "id": "cmd_001",
  "status": "ok",
  "data": {
    "item": "Base.Hammer",
    "added": 1
  },
  "tick": 4821
}
```

Error result:

```json
{
  "id": "cmd_001",
  "status": "error",
  "error": "Item type 'Base.FakeItem' not found",
  "tick": 4822
}
```

### Command Reference

#### Inventory

| Command | Params | Returns |
|---------|--------|---------|
| `spawn_item` | `item, count?` | `{ added }` |
| `remove_item` | `item, count?` | `{ removed }` |
| `clear_inventory` | — | `{ cleared }` |
| `get_inventory` | `filter?` | `[{ type, name, count }]` |
| `has_item` | `item, count?` | `{ found: bool, count }` |

#### World / Tiles

| Command | Params | Returns |
|---------|--------|---------|
| `teleport` | `x, y, z` | `{ pos }` |
| `teleport_offset` | `dx, dy` | `{ pos }` |
| `get_tile` | `x, y, z` | `{ objects[], zombies[], items[] }` |
| `get_tile_offset` | `dx, dy` | same |
| `place_object` | `x, y, z, sprite, props?` | `{ index }` |
| `remove_object` | `x, y, z, index` | `{ removed }` |

#### Zombies

| Command | Params | Returns |
|---------|--------|---------|
| `spawn_zombie` | `x, y, z, count?` | `{ ids[], positions[] }` |
| `spawn_zombie_offset` | `dx, dy, count?` | same |
| `kill_zombies` | `radius` | `{ killed }` |
| `get_zombie` | `id` | `{ alive, health, pos, isKnockedDown, isCrawling }` |
| `move_zombie` | `id, x, y, z` | `{ pos }` |

Note: `move_zombie` teleports a zombie directly onto a tile — bypasses pathfinding entirely. For trigger tests, spawn a zombie anywhere, then `move_zombie` it onto the wire tile. Deterministic, fast, no waiting for AI.

#### Game State

| Command | Params | Returns |
|---------|--------|---------|
| `get_status` | — | `{ version, mods[], player_pos, game_time, tick }` |
| `set_godmode` | `enabled` | `{ godmode }` |
| `set_invisible` | `enabled` | `{ invisible }` |
| `advance_time` | `hours` | `{ game_time }` |

#### Mod Interaction (the escape hatch)

| Command | Params | Returns |
|---------|--------|---------|
| `run_lua` | `code` | `{ result }` — return value of the code |
| `get_global` | `path` | `{ value }` — e.g. `"DeadwireNetwork.tiles"` |
| `call_function` | `path, args[]` | `{ result }` |
| `get_moddata` | `key` | `{ value }` |
| `set_sandbox_var` | `mod, key, value` | `{ set }` |

`run_lua` is the universal escape hatch. Any mod-specific logic Claude Code needs to test, it writes inline Lua:

```bash
python scripts/cmd.py run_lua "return DeadwireNetwork.getTile(10802, 9800, 0)"
python scripts/cmd.py run_lua "return #DeadwireNetwork.getAllTiles()"
python scripts/cmd.py run_lua "return getPlayer():getSlowFactor()"
```

#### Observation (Instrumentation)

| Command | Params | Returns |
|---------|--------|---------|
| `capture_sounds` | `enabled` | `{ capturing }` |
| `get_sounds` | `since_tick?` | `[{ name?, x, y, z, radius, volume, tick }]` |
| `capture_events` | `event_name, enabled` | `{ capturing }` |
| `get_events` | `event_name, since_tick?` | `[{ data, tick }]` |
| `get_log` | `lines?, filter?` | `[{ line, tick }]` |

Sound instrumentation works by wrapping PZ's sound APIs:

```lua
local origAddSound = getWorldSoundManager().addSound
getWorldSoundManager().addSound = function(self, src, x, y, z, rad, vol, ...)
    TestPilot.recordSound({ x=x, y=y, z=z, radius=rad, volume=vol, tick=getTick() })
    return origAddSound(self, src, x, y, z, rad, vol, ...)
end

local origPlayWorld = getSoundManager().PlayWorldSound
getSoundManager().PlayWorldSound = function(self, name, source, ...)
    TestPilot.recordSound({ name=name, tick=getTick() })
    return origPlayWorld(self, name, source, ...)
end
```

This captures the *call*, including the sound name (e.g. `"DeadwireBellRing"`), without needing to hear audio.

#### Timing

| Command | Params | Returns |
|---------|--------|---------|
| `wait_ticks` | `ticks` | `{ waited }` — harness delays before accepting next command |
| `wait_seconds` | `seconds` | `{ waited }` |
| `wait_condition` | `lua_expr, timeout_s` | `{ met: bool, waited_ticks }` |

---

## Layer 2: Python Scripts

Thin wrappers that Claude Code calls via `bash`. No framework, no complexity — just files.

### scripts/launch.py

```bash
python scripts/launch.py --mod Deadwire --mod AnotherMod --spawn 10800,9800
```

What it does:
1. Syncs mod source folders to `~/Zomboid/mods/` (copies from registered paths in config)
2. Ensures TestPilot harness mod is installed
3. Generates debug scenario `~/Zomboid/Sandbox/TestPilot.cfg` (preset: god mode, no hunger, etc.)
4. Clears old IPC files from `~/Zomboid/TestPilot/`
5. Launches PZ with `-debug` flag
6. Navigates main menu → debug scenario (PyAutoGUI clicks at known coordinates)
7. Polls `~/Zomboid/TestPilot/status.json` until harness reports ready
8. Prints `READY` to stdout

### scripts/cmd.py

```bash
python scripts/cmd.py <action> [params...]
python scripts/cmd.py spawn_item Base.Hammer
python scripts/cmd.py spawn_item Base.Hammer --count 5
python scripts/cmd.py run_lua "return getPlayer():getX()"
python scripts/cmd.py query has_item Base.Hammer
python scripts/cmd.py get_tile 10802 9800 0
```

What it does:
1. Builds command JSON from CLI args
2. Writes to `~/Zomboid/TestPilot/command.json`
3. Polls `~/Zomboid/TestPilot/result.json` (timeout: 30s default)
4. Prints result JSON to stdout
5. Exits with code 0 (ok) or 1 (error/timeout)

Claude Code reads the stdout directly. No parsing layer — just raw JSON.

### scripts/screenshot.py

```bash
python scripts/screenshot.py                          # Full PZ window
python scripts/screenshot.py --region 10802,9800,128  # Area around world coord
python scripts/screenshot.py --output sprites.png     # Custom filename
```

What it does:
1. Finds PZ window (pygetwindow)
2. Captures screenshot (Pillow/mss)
3. Optionally crops to a region around world coordinates (needs player pos from status.json to calculate screen offset)
4. Saves to `~/Zomboid/TestPilot/screenshots/latest.png` (or custom path)
5. Prints file path to stdout

Claude Code then views the image directly — it can see sprites, UI, world state.

### scripts/shutdown.py

```bash
python scripts/shutdown.py
```

Kills PZ process. Collects final log. Cleans up.

### scripts/suite.py

```bash
python scripts/suite.py path/to/tests.json
python scripts/suite.py path/to/tests.json --test craft_tincan_kit  # Single test
```

Runs a batch test suite (see format below). Executes each test's steps sequentially via the same command.json/result.json IPC. Prints summary JSON to stdout.

For simple/interactive testing, Claude Code doesn't need suites at all — it just calls `cmd.py` in sequence and makes judgments on the fly.

---

## Screenshot Strategy

Screenshots are for what Lua API can't verify. Claude Code views the PNG and uses its own vision to evaluate.

### When Claude Code takes screenshots

| Scenario | What it's checking | How |
|----------|-------------------|-----|
| After placing a wire | Correct sprite rendered on tile | `screenshot.py --region {x},{y},128` → view PNG |
| After zombie trigger | Visual effects (zombie stumble, sparks) | screenshot → view |
| UI elements | Context menus, mod panels | screenshot → view |
| Sprite orientation | North vs East facing | screenshot → view |
| Debug: something failed | What does the game look like right now? | `screenshot.py` → view |
| Visual regression | Compare to known-good reference | screenshot → save, compare later |

### What Lua API covers (no screenshot needed)

- Inventory contents, counts
- Object on tile (type, sprite name, modData, properties)
- Zombie state (alive, knocked down, crawling, health, position)
- Player state (health, slow factor, position)
- Wire network state (registered tiles, cooldowns, trigger counts)
- Sound/event calls (via instrumentation)
- Console errors
- ModData / SandboxVars

### Coverage estimate

For a typical PZ mod like Deadwire:
- **~80%** of tests: fully verifiable via Lua API + instrumentation (no screenshots)
- **~15%** of tests: need screenshot verification (sprites, visual effects)
- **~5%** of tests: need human in-game (audio quality, "feel", edge cases)

---

## Test Suite Format (optional, for batch runs)

Mods can include test suite JSON files. These live in the mod's own repo, not in PZ Test Pilot.

```
deadwire/
├── Contents/mods/Deadwire/...
└── suites/
    ├── smoke.json          ← Quick sanity check
    └── sprint3.json        ← Full regression
```

Suite format:

```json
{
  "name": "Deadwire Smoke Test",
  "launch": {
    "mods": ["Deadwire"],
    "spawn": [10800, 9800]
  },
  "tests": [
    {
      "id": "craft_tincan_kit",
      "name": "Craft tin can trip line kit",
      "steps": [
        { "cmd": "clear_inventory" },
        { "cmd": "spawn_item", "params": ["Base.TinCan", 2] },
        { "cmd": "spawn_item", "params": ["Base.Wire", 1] },
        { "cmd": "spawn_item", "params": ["Base.Twine", 2] },
        { "cmd": "run_lua", "code": "RecipeManager.PerformMakeItem(...)" },
        { "cmd": "has_item", "params": ["Base.Deadwire_TinCanTripLineKit"],
          "expect": { "found": true } }
      ]
    },
    {
      "id": "place_and_trigger",
      "name": "Place wire, zombie triggers it",
      "steps": [
        { "cmd": "spawn_item", "params": ["Base.Deadwire_TinCanTripLineKit"] },
        { "cmd": "run_lua", "code": "DeadwireWireManager.createWire(player, 'tin_can_tripline', ...)" },
        { "cmd": "get_tile_offset", "params": [2, 0],
          "expect": { "has_object_type": "IsoThumpable" } },
        { "cmd": "capture_sounds", "params": [true] },
        { "cmd": "spawn_zombie", "params": [10802, 9800, 0] },
        { "cmd": "wait_ticks", "params": [60] },
        { "cmd": "get_sounds", "expect": { "min_count": 1 } },
        { "cmd": "get_tile_offset", "params": [2, 0],
          "expect": { "has_object_type": null },
          "note": "Wire should be destroyed after trigger" }
      ]
    }
  ]
}
```

Suite results (printed to stdout):

```json
{
  "name": "Deadwire Smoke Test",
  "duration_s": 34,
  "total": 2, "passed": 2, "failed": 0,
  "results": [
    { "id": "craft_tincan_kit", "status": "PASSED", "duration_ms": 2100 },
    { "id": "place_and_trigger", "status": "PASSED", "duration_ms": 8400 }
  ]
}
```

But again — suites are optional. Claude Code can just freestyle commands interactively.

---

## Configuration

`pz-test-pilot.json` in the project root:

```json
{
  "pz_install": "C:/Program Files (x86)/Steam/steamapps/common/ProjectZomboid",
  "pz_user": "C:/Users/roban/Zomboid",
  "pz_exe": "ProjectZomboid64.exe",
  "launch_args": ["-debug"],

  "testpilot_dir": "C:/Users/roban/Zomboid/TestPilot",
  "poll_interval_ms": 200,
  "command_timeout_s": 30,

  "navigator": {
    "resolution": [1920, 1080],
    "method": "debug_scenario"
  },

  "mods": {
    "Deadwire": "C:/xampp/htdocs/deadwire/Contents/mods/Deadwire",
    "GenNetwork": "C:/xampp/htdocs/gen-network/Contents/mods/GenNetwork"
  }
}
```

Claude Code reads this once at start and knows where everything is.

---

## File Structure

```
pz-test-pilot/
├── README.md
├── ARCHITECTURE.md
├── pz-test-pilot.json             ← Config (paths, mods)
│
├── harness/                        ← Lua mod installed into PZ
│   ├── mod.info
│   └── media/
│       └── lua/
│           ├── client/TestPilot/
│           │   ├── Main.lua        ← OnGameStart, OnTick poll loop
│           │   ├── Commands.lua    ← Action dispatch + execution
│           │   └── Instrument.lua  ← Sound/event capture wrappers
│           └── shared/TestPilot/
│               ├── FileIO.lua      ← Read/write JSON to TestPilot dir
│               └── Json.lua        ← Minimal JSON parser for Kahlua
│
├── scripts/                        ← Python utilities Claude Code calls
│   ├── launch.py                   ← Sync mods, start PZ, navigate menus
│   ├── cmd.py                      ← Send command, poll result, print JSON
│   ├── screenshot.py               ← Capture PZ window to PNG
│   ├── shutdown.py                 ← Kill PZ
│   ├── suite.py                    ← Batch test runner
│   └── config.py                   ← Shared config loader
│
├── scenarios/                      ← Debug scenario templates
│   └── TestPilot.cfg               ← Default sandbox settings
│
└── docs/
    ├── COMMANDS.md                  ← Full command reference
    └── WRITING-TESTS.md            ← Guide for mod authors
```

Mod projects keep their own test suites:

```
deadwire/
├── Contents/mods/Deadwire/...
└── suites/
    ├── smoke.json
    └── sprint3-full.json

gen-network/
├── Contents/mods/GenNetwork/...
└── suites/
    └── regression.json
```

---

## Claude Code Workflow

A typical testing session looks like this from Claude Code's perspective:

```
User: "Test the Deadwire wire placement — make sure tin can tripline places correctly"

Claude Code thinks:
  1. I know Deadwire uses WireManager.createWire() and WireNetwork
  2. I need to: spawn kit → call placement → check tile → check network → screenshot sprite

Claude Code runs:
  $ python scripts/launch.py --mod Deadwire --spawn 10800,9800
  → stdout: "READY — player at 10800,9800,0"

  $ python scripts/cmd.py spawn_item Base.Deadwire_TinCanTripLineKit
  → stdout: { "status": "ok", "data": { "added": 1 } }

  $ python scripts/cmd.py run_lua "DeadwireWireManager.createWire(getPlayer(), 'tin_can_tripline', getSquare(10802,9800,0))"
  → stdout: { "status": "ok", "data": { "result": true } }

  $ python scripts/cmd.py get_tile 10802 9800 0
  → stdout: { "objects": [{ "type": "IsoThumpable", "sprite": "deadwire_01_0", ... }] }

  $ python scripts/cmd.py run_lua "return DeadwireNetwork.getTile(10802, 9800, 0)"
  → stdout: { "data": { "result": { "wireType": "tin_can_tripline", "cooldown": false } } }

  $ python scripts/screenshot.py --region 10802,9800,128
  → saves PNG, Claude Code views it
  → "I can see the tin can tripline sprite on the tile, looks correct"

Claude Code reports:
  "Wire placement working. Object created on tile as IsoThumpable with correct sprite.
   Network entry registered. Screenshot confirms visual rendering."
```

No API tokens burned. No MCP infrastructure. Just shell commands and file reads.

---

## Development Phases

### Phase 1: Spike — Can PZ Lua do file I/O?

Build a 20-line test mod:
```lua
Events.OnGameStart.Add(function()
    local f = io.open(os.getenv("USERPROFILE") .. "/Zomboid/TestPilot/hello.json", "w")
    f:write('{"status":"alive","tick":0}')
    f:close()
end)
```

If this writes the file → filesystem IPC works → everything else is buildable.
If not → investigate Java FileWriter interop in Kahlua.

**This is the single most important validation.** Do this first before writing anything else.

### Phase 2: Lua Harness Core

- JSON parser (dkjson or hand-rolled)
- File I/O wrapper (read command, write result)
- OnTick poll loop
- Core commands: spawn_item, has_item, get_inventory, teleport, get_tile, run_lua, wait_ticks
- Status heartbeat

### Phase 3: Python cmd.py

- Write command JSON, poll for result, print stdout
- Timeout handling
- Clean arg parsing for common commands

### Phase 4: Python launch.py

- Mod folder sync (robocopy/shutil)
- Scenario .cfg generation
- PZ process launch
- Menu navigation (PyAutoGUI) — or manual for now

### Phase 5: Screenshot + Advanced Commands

- screenshot.py with window capture
- Region cropping (world coord → screen coord)
- Sound/event instrumentation in harness
- Zombie commands (spawn, move, get state)
- wait_condition

### Phase 6: suite.py (Batch Runner)

- Parse suite JSON
- Execute steps sequentially
- Collect pass/fail
- Print summary

---

## What's Testable

| Category | Method | Screenshot needed? |
|----------|--------|-------------------|
| Item in inventory | `has_item` | No |
| Recipe consumes materials | `has_item` before/after | No |
| Object placed on tile | `get_tile` | No |
| Object has correct sprite name | `get_tile` → sprite field | No |
| Sprite actually renders | screenshot | **Yes** |
| Wire in network table | `run_lua` → DeadwireNetwork | No |
| Zombie knockdown | `get_zombie` → isKnockedDown | No |
| Player slow effect | `run_lua` → getSlowFactor | No |
| Sound function called | `get_sounds` (instrumented) | No |
| Correct sound name | `get_sounds` → name field | No |
| Wire destroyed after trigger | `get_tile` (object gone) | No |
| Cooldown set | `run_lua` → isOnCooldown | No |
| Dedup prevented double fire | `get_sounds` → count | No |
| SandboxVars disable | `set_sandbox_var` + test | No |
| UI/context menu | screenshot | **Yes** |
| Sprite orientation | screenshot | **Yes** |
| Sound actually plays | — | **Human** |
| Gameplay feel | — | **Human** |

~80% Lua API, ~15% screenshots, ~5% human verification.

---

## Technical Risks & Spikes

| Risk | Impact | Spike |
|------|--------|-------|
| Kahlua `io.open()` might not work | Entire IPC breaks | **Phase 1 spike — do first** |
| No JSON library in Kahlua | Can't parse commands | Test dkjson, or write minimal parser |
| `loadstring()` restricted | `run_lua` broken | Test in harness; fallback to function registry |
| Zombie teleport janky | Trigger tests unreliable | Test `setX/setY` vs `addZombie` at coords |
| PZ window capture on Windows | Screenshot tool broken | Test mss/pyautogui with PZ running |
| Menu navigation brittle | launch.py unreliable | Start with manual nav, automate later |
| `RecipeManager` needs UI context | Can't programmatic craft | Test PerformMakeItem; may need run_lua workaround |

---

## Comparable Tools

| Tool | Domain | What it does |
|------|--------|-------------|
| Playwright | Browsers | Generic browser automation primitives |
| Laravel Dusk | Laravel apps | E2E browser tests |
| Mineflayer + Minecraft MCP | Minecraft | Control game via JS API |
| **PZ Test Pilot** | **Project Zomboid** | **Control game via Lua harness + filesystem IPC** |

Key difference: Mineflayer has a network protocol into Minecraft. PZ has no such thing, so we use a Lua mod + JSON files as the bridge. The abstraction level is the same — send commands, get results, view state.
