"""
PZ Test Pilot — Config Loader

Loads pz-test-pilot.json from the project root.
Validates required fields and paths.

Usage as module:
    from config import load
    cfg = load()

Usage as CLI:
    python scripts/config.py         # Print config
    python scripts/config.py --check # Validate only
"""

import json
import sys
from pathlib import Path
from typing import Optional

# Project root: parent of scripts/
PROJECT_ROOT = Path(__file__).resolve().parent.parent
CONFIG_PATH = PROJECT_ROOT / "pz-test-pilot.json"

REQUIRED_KEYS = [
    "pz_install",
    "pz_user",
    "pz_exe",
    "testpilot_dir",
    "mods",
]

DEFAULTS = {
    "launch_args": ["-debug"],
    "poll_interval_ms": 200,
    "command_timeout_s": 30,
}


def load(config_path: Optional[Path] = None) -> dict:
    """Load config, apply defaults. Exits on error."""
    path = config_path or CONFIG_PATH
    if not path.exists():
        print(f"ERROR: Config not found: {path}", file=sys.stderr)
        print("Create pz-test-pilot.json in the project root.", file=sys.stderr)
        sys.exit(1)

    with open(path, "r", encoding="utf-8") as f:
        try:
            cfg = json.load(f)
        except json.JSONDecodeError as e:
            print(f"ERROR: Invalid JSON in {path}: {e}", file=sys.stderr)
            sys.exit(1)

    for key, default in DEFAULTS.items():
        cfg.setdefault(key, default)

    return cfg


def validate(cfg: dict) -> list:
    """Validate config. Returns list of error strings (empty = valid)."""
    errors = []

    for key in REQUIRED_KEYS:
        if key not in cfg:
            errors.append(f"Missing required key: '{key}'")

    for key in ("pz_install", "pz_user"):
        if key in cfg and not Path(cfg[key]).exists():
            errors.append(f"Path does not exist: {key} = '{cfg[key]}'")

    if "pz_install" in cfg and "pz_exe" in cfg:
        exe = Path(cfg["pz_install"]) / cfg["pz_exe"]
        if not exe.exists():
            errors.append(f"PZ executable not found: {exe}")

    if "mods" in cfg:
        for name, path in cfg["mods"].items():
            if not Path(path).exists():
                errors.append(f"Mod path does not exist: {name} = '{path}'")

    return errors


def main():
    import argparse
    parser = argparse.ArgumentParser(description="PZ Test Pilot config")
    parser.add_argument("--check", action="store_true", help="Validate and exit")
    args = parser.parse_args()

    cfg = load()
    errors = validate(cfg)

    if args.check:
        if errors:
            for e in errors:
                print(f"  ERROR: {e}", file=sys.stderr)
            sys.exit(1)
        print("Config OK")
        sys.exit(0)

    if errors:
        for e in errors:
            print(f"  WARNING: {e}", file=sys.stderr)
    print(json.dumps(cfg, indent=2))


if __name__ == "__main__":
    main()
