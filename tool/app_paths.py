"""Where Anthorum keeps files outside the vault (docs/app-folders.md).

Mirrors packages/anthorum_core/lib/src/app_paths.dart so the app, the CLI and
the workers agree. Standard library only; computed at call time so tests can
point HOME or ANTHORUM_APP_DIR elsewhere.
"""
import os
import sys
from pathlib import Path


def support_dir() -> Path:
    """App state: keys.json, backups/, workers/, dev/."""
    override = os.environ.get("ANTHORUM_APP_DIR", "").strip()
    if override:
        return Path(override)
    home = Path.home()
    if sys.platform == "darwin":
        return home / "Library/Application Support/org.anthorum.app"
    if sys.platform == "win32":
        return Path(os.environ.get("APPDATA") or home / "AppData/Roaming") / "org.anthorum" / "Anthorum"
    data = os.environ.get("XDG_DATA_HOME", "").strip() or home / ".local/share"
    return Path(data) / "org.anthorum.app"


def logs_dir() -> Path:
    home = Path.home()
    if sys.platform == "darwin":
        return home / "Library/Logs/Anthorum"
    if sys.platform == "win32":
        return Path(os.environ.get("LOCALAPPDATA") or home / "AppData/Local") / "Anthorum" / "logs"
    state = os.environ.get("XDG_STATE_HOME", "").strip() or home / ".local/state"
    return Path(state) / "anthorum"


def keys_path() -> Path:
    """keys.json; the old ~/.tylog/keys.json until the app has moved it."""
    new = support_dir() / "keys.json"
    old = Path.home() / ".tylog/keys.json"
    return old if not new.exists() and old.exists() else new


def backups_dir() -> Path:
    return support_dir() / "backups"


def workers_dir() -> Path:
    return support_dir() / "workers"


def dev_dir(name: str = "") -> Path:
    """Developer tool output (benchmarks, gold sets, persona runs)."""
    base = support_dir() / "dev"
    return base / name if name else base
