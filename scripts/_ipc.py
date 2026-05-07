"""
PZ Test Pilot — Internal IPC Module

Handles atomic file writes, command polling, and heartbeat detection
for the TestPilot IPC directory (~/Zomboid/Lua/TestPilot/).

Not a CLI script. Imported by other scripts.
"""

import json
import os
import time
import uuid
from pathlib import Path
from typing import Any, Optional


class IPCError(Exception):
    """Base exception for IPC failures."""


class CommandTimeout(IPCError):
    """Raised when polling for result.json exceeds timeout."""


class HarnessDead(IPCError):
    """Raised when heartbeat goes stale during polling."""


def ipc_dir(config: dict) -> Path:
    """Return the IPC directory path, ensuring it exists."""
    p = Path(config["testpilot_dir"])
    p.mkdir(parents=True, exist_ok=True)
    return p


def generate_command_id() -> str:
    """Short unique ID for command correlation."""
    return f"cmd_{uuid.uuid4().hex[:8]}"


def atomic_write_json(filepath: Path, data: dict) -> None:
    """
    Write JSON atomically: write to .tmp, then os.replace().
    os.replace() is atomic on NTFS for same-volume renames.
    """
    tmp_path = filepath.with_suffix(".tmp")
    try:
        with open(tmp_path, "w", encoding="utf-8") as f:
            json.dump(data, f, separators=(",", ":"))
            f.flush()
            os.fsync(f.fileno())
        os.replace(str(tmp_path), str(filepath))
    except Exception:
        try:
            tmp_path.unlink(missing_ok=True)
        except OSError:
            pass
        raise
    # Write .ready sentinel so Lua knows the file is complete
    ready_path = filepath.parent / (filepath.name + ".ready")
    with open(ready_path, "w", encoding="utf-8") as f:
        f.write("1")


def read_json_if_exists(filepath: Path) -> Optional[dict]:
    """Read a JSON file if it exists, return None otherwise."""
    if not filepath.exists():
        return None
    try:
        with open(filepath, "r", encoding="utf-8") as f:
            content = f.read().strip()
            if not content:
                return None
            return json.loads(content)
    except (json.JSONDecodeError, OSError):
        return None


def read_and_delete_json(filepath: Path) -> dict:
    """Read a JSON file, parse it, delete it + its sentinel, return data."""
    with open(filepath, "r", encoding="utf-8") as f:
        content = f.read().strip()
        data = json.loads(content)
    filepath.unlink(missing_ok=True)
    ready_path = filepath.parent / (filepath.name + ".ready")
    ready_path.unlink(missing_ok=True)
    return data


def send_command(config: dict, action: str, params: dict) -> dict:
    """
    Full IPC cycle:
    1. Build command JSON with unique ID
    2. Atomic-write to command.json
    3. Poll for result.json (matching ID)
    4. Return result dict

    Raises CommandTimeout or HarnessDead on failure.
    """
    ipc = ipc_dir(config)
    cmd_id = generate_command_id()
    command = {"id": cmd_id, "action": action, "params": params}

    command_path = ipc / "command.json"
    result_path = ipc / "result.json"
    status_path = ipc / "status.json"

    # Clean stale result from prior run
    result_path.unlink(missing_ok=True)
    result_ready = ipc / "result.json.ready"
    result_ready.unlink(missing_ok=True)

    # Write command
    atomic_write_json(command_path, command)

    # Poll for result
    poll_interval = config.get("poll_interval_ms", 200) / 1000.0
    timeout = config.get("command_timeout_s", 30)
    deadline = time.monotonic() + timeout
    last_heartbeat_tick = _get_heartbeat_tick(status_path)
    heartbeat_stale_count = 0

    while time.monotonic() < deadline:
        # Check if result.ready sentinel exists (Lua signals completion)
        if result_ready.exists() and result_path.exists():
            try:
                result = read_and_delete_json(result_path)
                if result.get("id") == cmd_id:
                    return result
                # Wrong ID — stale, discard and keep polling
            except (json.JSONDecodeError, OSError):
                pass  # Partial write, retry next poll

        # Heartbeat check every ~2 seconds
        current_tick = _get_heartbeat_tick(status_path)
        if current_tick is not None and current_tick == last_heartbeat_tick:
            heartbeat_stale_count += 1
            if heartbeat_stale_count > (6.0 / poll_interval):
                raise HarnessDead(
                    f"Harness heartbeat stale at tick {current_tick}. "
                    "PZ may have crashed or frozen."
                )
        else:
            heartbeat_stale_count = 0
            last_heartbeat_tick = current_tick

        time.sleep(poll_interval)

    # Timeout — clean up
    command_path.unlink(missing_ok=True)
    cmd_ready = ipc / "command.json.ready"
    cmd_ready.unlink(missing_ok=True)
    raise CommandTimeout(
        f"No result for '{action}' (id={cmd_id}) within {timeout}s"
    )


def _get_heartbeat_tick(status_path: Path) -> Optional[float]:
    """Read the tick count from status.json."""
    data = read_json_if_exists(status_path)
    if data and "tick" in data:
        return data["tick"]
    return None


def clean_ipc_dir(config: dict) -> int:
    """Remove all .json and .ready and .tmp files from IPC directory."""
    ipc = ipc_dir(config)
    removed = 0
    for pattern in ("*.json", "*.json.ready", "*.tmp"):
        for f in ipc.glob(pattern):
            f.unlink(missing_ok=True)
            removed += 1
    return removed


def wait_for_status(config: dict, timeout: float = 120.0) -> dict:
    """
    Poll for status.json to appear with a valid tick count.
    Used by launch.py to detect when the harness is ready.
    """
    ipc = ipc_dir(config)
    status_path = ipc / "status.json"
    poll_interval = config.get("poll_interval_ms", 200) / 1000.0
    deadline = time.monotonic() + timeout

    while time.monotonic() < deadline:
        data = read_json_if_exists(status_path)
        if data and data.get("status") == "ready":
            return data
        time.sleep(poll_interval)

    raise CommandTimeout(
        f"Harness did not report ready within {timeout}s"
    )
