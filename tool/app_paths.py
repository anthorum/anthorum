"""Where Anthorum keeps files outside a vault (docs/app-folders.md).

Mirrors packages/anthorum_core/lib/src/app_paths.dart so the app, the CLI and
the workers agree. Standard library only; computed at call time so tests can
point HOME, ANTHORUM_HOME or ANTHORUM_APP_DIR elsewhere.

- anthorum_dir(): the one folder the person chose (default Documents/Anthorum).
- support_dir(): its System folder (settings, database, backups, logs).
- machine_dir(): the OS app folder for what must not travel with a copy:
  the worker key mirror and developer tooling.
"""
import os
import subprocess
import sys
from pathlib import Path


def _home_pointer():
    """The non-default Anthorum folder this computer remembers, or None."""
    try:
        if sys.platform == "win32":
            import winreg
            try:
                with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Anthorum") as key:
                    return winreg.QueryValueEx(key, "Home")[0] or None
            except FileNotFoundError:
                return None  # nothing chosen
        if sys.platform == "darwin":
            out = subprocess.run(["defaults", "read", "org.anthorum.app", "AnthorumHome"],
                                 capture_output=True, text=True, timeout=5)
            if out.returncode and "does not exist" not in out.stderr:  # that is: nothing chosen
                raise OSError(out.stderr.strip() or f"defaults ended with {out.returncode}")
            return out.stdout.strip() or None if out.returncode == 0 else None
        config = os.environ.get("XDG_CONFIG_HOME", "").strip() or Path.home() / ".config"
        pointer = Path(config) / "anthorum/home"
        return pointer.read_text().strip() or None if pointer.is_file() else None
    except Exception as error:
        # The default folder is used then, which can be the wrong one: say so.
        print(f"The chosen Anthorum folder can't be read, using the default: {error}", file=sys.stderr)
        return None


def anthorum_dir() -> Path:
    chosen = os.environ.get("ANTHORUM_HOME", "").strip() or _home_pointer()
    return Path(chosen) if chosen else Path.home() / "Documents/Anthorum"


def support_dir() -> Path:
    """App state: settings, backups, logs."""
    override = os.environ.get("ANTHORUM_APP_DIR", "").strip()
    return Path(override) if override else anthorum_dir() / "System"


def machine_dir() -> Path:
    home = Path.home()
    if sys.platform == "darwin":
        return home / "Library/Application Support/org.anthorum.app"
    if sys.platform == "win32":
        return Path(os.environ.get("LOCALAPPDATA") or home / "AppData/Local") / "Anthorum"
    data = os.environ.get("XDG_DATA_HOME", "").strip() or home / ".local/share"
    return Path(data) / "org.anthorum.app"


def logs_dir() -> Path:
    return support_dir() / "logs"


def keys_path() -> Path:
    """keys.json; the old ~/.tylog/keys.json until the app has moved it."""
    new = machine_dir() / "keys.json"
    old = Path.home() / ".tylog/keys.json"
    return old if not new.exists() and old.exists() else new


def key_name(server_id: str, url: str) -> str:
    """The name of a server's key in keys.json: a key belongs to one address (lib/ai/api_keys.dart)."""
    return f"{server_id} {url.strip().rstrip('/')}"


def server_key(keys: dict, server_id: str, url: str):
    """The key for this server at this address, or None. A plain id counts only in a file without any address:
    one made by hand, or by an app that has not opened its vault since the update."""
    key = keys.get(key_name(server_id, url))
    if key is None and not any(" " in name for name in keys):
        key = keys.get(server_id)
    return key if isinstance(key, str) and key else None


def backups_dir() -> Path:
    return support_dir() / "backups"


def workers_dir() -> Path:
    return machine_dir() / "workers"


def dev_dir(name: str = "") -> Path:
    """Developer tool output (benchmarks, gold sets, persona runs)."""
    base = machine_dir() / "dev"
    return base / name if name else base
