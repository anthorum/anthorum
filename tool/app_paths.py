"""Where Anthorum keeps files outside a vault (docs/app-folders.md).

Mirrors packages/anthorum_core/lib/src/app_paths.dart so the app, the CLI and
the workers agree. Standard library only; computed at call time so tests can
point HOME, ANTHORUM_HOME or ANTHORUM_APP_DIR elsewhere.

- anthorum_dir(): the one folder the person chose (default Documents/Anthorum).
- support_dir(): its System folder (settings, database, backups, logs).
- machine_dir(): the OS app folder for what must not travel with a copy:
  the worker key mirror and developer tooling.
"""
import ipaddress
import os
import re
import subprocess
import sys
from pathlib import Path
from urllib.parse import urlsplit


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


_LOCAL_NAMES = (".localhost", ".local", ".lan", ".home", ".internal", ".home.arpa", ".ts.net")
_LOCAL_NETWORKS = [ipaddress.ip_network(n) for n in (
    "127.0.0.0/8", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16", "100.64.0.0/10",
    "::1/128", "fc00::/7", "fe80::/10")]


def is_public_server(url: str) -> bool:
    """Whether the server is outside this computer's own networks; the same rule as lib/ai/server_reach.dart.
    An address that can't be read counts as public."""
    try:
        host = (urlsplit(url.strip()).hostname or "").rstrip(".")
    except ValueError:
        return True
    if not host:
        return True
    try:
        address = ipaddress.ip_address(host.split("%")[0])
    except ValueError:
        if re.fullmatch(r"0x[0-9a-f]+|\d+", host):  # an address written as one number
            return True
        return "." in host and not host.endswith(_LOCAL_NAMES)
    address = getattr(address, "ipv4_mapped", None) or address
    return not any(address in network for network in _LOCAL_NETWORKS if network.version == address.version)


def key_to_send(url: str, key):
    """`key`, or None when it would cross the internet readable by everyone: the app refuses that too, but ai.json
    can hold such an address from before, by hand or from another device."""
    return None if not key or (url.strip().lower().startswith("http:") and is_public_server(url)) else key


def backups_dir() -> Path:
    return support_dir() / "backups"


def workers_dir() -> Path:
    return machine_dir() / "workers"


def dev_dir(name: str = "") -> Path:
    """Developer tool output (benchmarks, gold sets, persona runs)."""
    base = machine_dir() / "dev"
    return base / name if name else base
