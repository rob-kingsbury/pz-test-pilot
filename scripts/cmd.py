"""
PZ Test Pilot — Command Sender

Send a command to the harness and print the result as JSON.

Usage:
    python scripts/cmd.py <action> [params...] [--timeout N] [--pretty]

Examples:
    python scripts/cmd.py get_status
    python scripts/cmd.py spawn_item Base.Hammer
    python scripts/cmd.py spawn_item item=Base.Hammer count=5
    python scripts/cmd.py run_lua "return getPlayer():getX()"
    python scripts/cmd.py get_tile 10802 9800 0
    python scripts/cmd.py has_item Base.Hammer
    python scripts/cmd.py teleport x=10802 y=9800 z=0
"""

import argparse
import json
import sys
from pathlib import Path

# Add scripts dir to path for sibling imports
sys.path.insert(0, str(Path(__file__).resolve().parent))

from config import load as load_config
from _ipc import send_command, CommandTimeout, HarnessDead

# Maps action names to ordered parameter names for positional shorthand.
PARAM_SCHEMAS = {
    "spawn_item":          ["item", "count"],
    "remove_item":         ["item", "count"],
    "has_item":            ["item", "count"],
    "get_tile":            ["x", "y", "z"],
    "get_tile_offset":     ["dx", "dy"],
    "teleport":            ["x", "y", "z"],
    "teleport_offset":     ["dx", "dy"],
    "spawn_zombie":        ["x", "y", "z", "count"],
    "spawn_zombie_offset": ["dx", "dy", "count"],
    "kill_zombies":        ["radius"],
    "get_zombie":          ["radius"],
    "move_zombie":         ["id", "x", "y", "z"],
    "set_godmode":         ["enabled"],
    "set_invisible":       ["enabled"],
    "advance_time":        ["hours"],
    "run_lua":             ["code"],
    "get_global":          ["path"],
    "call_function":       ["path"],
    "get_moddata":         ["key"],
    "set_sandbox_var":     ["var", "value"],
    "capture_sounds":      ["enabled"],
    "get_sounds":          ["since_tick"],
    "capture_events":      ["events", "enabled"],
    "get_events":          ["event_name", "since_tick"],
    "get_log":             ["count", "filter"],
    "wait_ticks":          ["ticks"],
    "wait_seconds":        ["seconds"],
    "wait_condition":      ["function_name", "timeout"],
    "get_status":          [],
    "clear_inventory":     [],
    "get_inventory":       ["filter"],
}

# Type coercion for known parameter names.
PARAM_TYPES = {
    "count": int, "x": int, "y": int, "z": int,
    "dx": int, "dy": int, "radius": int, "id": int,
    "hours": float, "seconds": float, "timeout": float,
    "ticks": int, "count": int, "since_tick": int,
    "enabled": lambda v: v.lower() in ("true", "1", "yes"),
}


def coerce(key: str, value: str):
    """Convert string value to appropriate type based on param name."""
    converter = PARAM_TYPES.get(key)
    if converter:
        try:
            return converter(value)
        except (ValueError, TypeError):
            return value
    return value


def parse_params(action: str, raw_args: list) -> dict:
    """Parse CLI args into a params dict."""
    params = {}
    positional = []

    for arg in raw_args:
        if "=" in arg and not arg.startswith('"') and not arg.startswith("return "):
            key, value = arg.split("=", 1)
            params[key] = coerce(key, value)
        else:
            positional.append(arg)

    if positional:
        schema = PARAM_SCHEMAS.get(action)
        if schema is None:
            # No schema — pass first positional as the action's natural param
            print(
                f"WARNING: No param schema for '{action}'. "
                "Use key=value syntax for clarity.",
                file=sys.stderr,
            )
            if len(positional) == 1:
                params["value"] = positional[0]
            else:
                params["values"] = positional
        else:
            for i, value in enumerate(positional):
                if i >= len(schema):
                    print(
                        f"ERROR: Too many positional args for '{action}' "
                        f"(max {len(schema)})",
                        file=sys.stderr,
                    )
                    sys.exit(1)
                key = schema[i]
                params[key] = coerce(key, value)

    return params


def main():
    parser = argparse.ArgumentParser(
        description="Send command to PZ Test Pilot harness",
    )
    parser.add_argument("action", help="Command action name")
    parser.add_argument("params", nargs="*", help="Parameters")
    parser.add_argument("--timeout", type=int, help="Override timeout (seconds)")
    parser.add_argument("--pretty", action="store_true", help="Pretty-print JSON")
    args = parser.parse_args()

    cfg = load_config()
    if args.timeout:
        cfg["command_timeout_s"] = args.timeout

    params = parse_params(args.action, args.params)

    try:
        result = send_command(cfg, args.action, params)
    except CommandTimeout as e:
        print(json.dumps({"status": "timeout", "error": str(e)}))
        sys.exit(1)
    except HarnessDead as e:
        print(json.dumps({"status": "harness_dead", "error": str(e)}))
        sys.exit(2)

    indent = 2 if args.pretty else None
    print(json.dumps(result, indent=indent))
    sys.exit(0 if result.get("status") == "ok" else 1)


if __name__ == "__main__":
    main()
