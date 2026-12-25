"""Enrichment records, one file per note folder (a journal month is one file).

Same layout as the app (packages/anthorum_core/lib/src/enrich.dart):
`_system/enrich/by-folder/<note folder>/mentions.json` maps a note's file
name ("2026-12-20.typ") to its record. The old one-file-per-note place,
`_system/enrich/mentions/<note path without .typ>.json`, is still read and is
moved into bundles by `bundle()` (thousands of tiny files made a first sync slow).
"""

import json
from pathlib import Path, PurePosixPath
import sys

import vault_files

LEGACY = "_system/enrich/mentions"
BUNDLES = "_system/enrich/by-folder"


def _read(path):
    try:
        value = json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    return value if isinstance(value, dict) else {}


class Damaged(ValueError):
    """A file that is there and can't be read. Writing over it would lose every other note's record."""


def _stored(path):
    """What a file holds before it is written again: {} when there is none, Damaged when it can't be read."""
    try:
        value = json.loads(Path(path).read_text(encoding="utf-8"))
    except FileNotFoundError:
        return {}
    except (OSError, ValueError) as error:
        raise Damaged(f"{path} can't be read ({error}); nothing was written to it") from error
    if not isinstance(value, dict):
        raise Damaged(f"{path} holds no records; nothing was written to it")
    return value


def _relative(vault, note):
    note = Path(note)
    if note.is_absolute():
        note = note.relative_to(vault)
    return PurePosixPath(note.as_posix())


def bundle_path(vault, note):
    parent = _relative(vault, note).parent
    base = Path(vault) / BUNDLES
    return (base if str(parent) == "." else base / parent) / "mentions.json"


def legacy_path(vault, note):
    return Path(vault) / LEGACY / _relative(vault, note).with_suffix(".json")


def read(vault, note, strict=False):
    """The note's record (bundle first, then the old per-note file), or {}. `strict` raises Damaged for a bundle
    that `write` would refuse."""
    record = (_stored if strict else _read)(bundle_path(vault, note)).get(_relative(vault, note).name)
    if isinstance(record, dict):
        return record
    return _read(legacy_path(vault, note))


def write(vault, note, record):
    """Puts the record in the note's folder bundle and drops its old file."""
    path = bundle_path(vault, note)
    bundle = _stored(path)
    bundle[_relative(vault, note).name] = record
    vault_files.write_json(path, bundle)
    legacy_path(vault, note).unlink(missing_ok=True)


def remove(vault, note):
    path = bundle_path(vault, note)
    bundle = _stored(path)
    if bundle.pop(_relative(vault, note).name, None) is not None:
        vault_files.write_json(path, bundle)
    legacy_path(vault, note).unlink(missing_ok=True)


def move(vault, old, new):
    """Moves a renamed note's record. True when it had one."""
    record = read(vault, old)
    if not record:
        return False
    remove(vault, old)
    write(vault, new, record)
    return True


def items(vault):
    """(note path, record) for every note, sorted by path; bundles win."""
    vault = Path(vault)
    found = {}
    base = vault / BUNDLES
    for path in sorted(base.rglob("mentions.json")) if base.is_dir() else []:
        folder = path.parent.relative_to(base).as_posix()
        for name, record in _read(path).items():
            if isinstance(record, dict):
                found[name if folder == "." else f"{folder}/{name}"] = record
    legacy = vault / LEGACY
    for path in sorted(legacy.rglob("*.json")) if legacy.is_dir() else []:
        note = path.relative_to(legacy).with_suffix(".typ").as_posix()
        if note not in found:
            record = _read(path)
            if record:
                found[note] = record
    return sorted(found.items())


def bundle(vault):
    """Moves every old per-note file into its folder bundle (a record already
    bundled wins) and deletes it. A file that can't be read stays where it is, and so do the records of a
    bundle that can't be read. Returns how many files moved."""
    vault = Path(vault)
    legacy = vault / LEGACY
    if not legacy.is_dir():
        return 0
    by_bundle, moved = {}, 0
    for path in sorted(legacy.rglob("*.json")):
        note = path.relative_to(legacy).with_suffix(".typ").as_posix()
        by_bundle.setdefault(bundle_path(vault, note), {})[PurePosixPath(note).name] = path
    for target, files in by_bundle.items():
        read = []
        try:
            current = _stored(target)
            for name, path in files.items():
                try:
                    record = _stored(path)
                except Damaged as error:
                    print(error, file=sys.stderr)
                    continue
                if record:
                    current.setdefault(name, record)
                read.append(path)
        except Damaged as error:
            print(error, file=sys.stderr)
            continue
        if current:
            vault_files.write_json(target, current)
        for path in read:
            path.unlink(missing_ok=True)
        moved += len(read)
    for folder in sorted((p for p in legacy.rglob("*") if p.is_dir()), key=lambda p: -len(p.parts)):
        try:
            folder.rmdir()
        except OSError:
            pass
    try:
        legacy.rmdir()
    except OSError:
        pass
    return moved


if __name__ == "__main__":
    import sys
    if len(sys.argv) != 2:
        sys.exit("usage: enrich_store.py <vault>  (bundles old per-note enrichment records)")
    print(f"bundled {bundle(sys.argv[1])} records")
