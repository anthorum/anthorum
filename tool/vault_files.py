"""Files of a vault, for the Python workers: written whole or not at all, never into a newer vault.

Every worker that writes into a vault uses `write_text` or `write_json`. The text goes to a temporary file beside
the target, which then takes its place: a stopped worker, a full disk or a sync that reads at that moment never
leaves half a file. Before a write the vault's format number is read (docs/vault-format.md, "Format number"): a
worker that is older than the vault stops, as the app does. Standard library only.
"""
import json
import os
import re
import sys
import time
from pathlib import Path

VAULT_FORMAT = 2  # the newest format these workers know; the same number as vaultFormat in storage.dart
FORMAT_PATH = "_system/settings/format.json"
FORMAT_LASTS = 30  # seconds before the number is read again: another device can convert a vault at any time
_read_at = {}  # vault -> (when, number)


class NewerVault(SystemExit):
    """A newer version converted the vault. It ends the worker, so no `except Exception` goes on writing."""


def check_format(vault, fresh=False):
    """Stops for a vault of a newer format. A missing or damaged number counts as none, as in the app."""
    vault = Path(vault)
    at, number = _read_at.get(vault, (None, None))
    if fresh or at is None or not 0 <= time.monotonic() - at < FORMAT_LASTS:
        try:
            found = json.loads((vault / FORMAT_PATH).read_text(encoding="utf-8"))
        except (OSError, ValueError):
            found = None
        number = found.get("format") if isinstance(found, dict) else None
        _read_at[vault] = (time.monotonic(), number)
    if type(number) is int and number > VAULT_FORMAT:
        raise NewerVault(f"A newer version of Anthorum changed this vault (format {number}, this worker knows "
                         f"{VAULT_FORMAT}). Update the workers: tool/install_worker.sh. Nothing was changed.")


def vault_of(path):
    """The vault a path is in, or None."""
    return next((folder for folder in Path(path).parents if (folder / "_system").is_dir()), None)


def write_text(path, text):
    """Puts `text` in the file in one step. Line ends stay as they are in `text`."""
    path = Path(os.path.realpath(path))  # a linked file stays a link
    vault = vault_of(path)
    if vault:
        check_format(vault)
    path.parent.mkdir(parents=True, exist_ok=True)
    # The app's clean-up removes a leftover of this name (maintenance.dart).
    temporary = path.with_name(f".tylog-{os.getpid()}{time.time_ns()}.tmp")
    try:
        with open(temporary, "x", encoding="utf-8", newline="") as file:
            file.write(text)
            file.flush()
            os.fsync(file.fileno())
        if path.exists():
            os.chmod(temporary, path.stat().st_mode & 0o777)
        os.replace(temporary, path)
    finally:
        temporary.unlink(missing_ok=True)


def write_json(path, data, indent=2):
    write_text(path, json.dumps(data, ensure_ascii=False, indent=indent) + "\n")


def read_text(path):
    """The file's text, or None with a line in the log: one unreadable file never stops a whole run."""
    try:
        with open(path, encoding="utf-8", newline="") as file:
            return file.read()
    except (OSError, UnicodeDecodeError) as error:
        print(f"skipped {Path(path).name}: {error}", file=sys.stderr)
        return None


_NOTE = re.compile(r"#show\s*:\s*(?:tylog|anthorum)\.note\.with\(")
_STRING = re.compile(r'"(?:\\.|[^"\\])*"')


def split_header(text):
    """(the arguments of the note's header, the text after it); ("", text) without a header."""
    start = _NOTE.search(text)
    if not start:
        return "", text
    at, depth = start.end(), 1
    while at < len(text):
        if text[at] == '"':
            string = _STRING.match(text, at)
            if not string:
                break
            at = string.end()
            continue
        depth += {"(": 1, ")": -1}.get(text[at], 0)
        if depth == 0:
            return text[start.end():at], text[at + 1:]
        at += 1
    return "", text
