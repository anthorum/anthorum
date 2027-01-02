#!/usr/bin/env python3
"""The picture of the parts of Anthorum, made from the code (WT.6).

    python3 tool/parts_picture.py          # writes docs/parts.md
    python3 tool/parts_picture.py --check  # fails when docs/parts.md is old (pre-push and CI)

Nothing in the page is drawn by hand: the packages and who uses whom come from
the pubspec.yaml files, the features and their groups from design/features.json,
and the folders of a box from the `_system/<folder>` names in each feature's
code. Two features that name the same folder work on the same data, so that is
where parts meet. The Mermaid text keeps to what Anthorum's own reader draws
(docs/modules/mermaid.md).
"""
import json
import re
import sys
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PAGE = "docs/parts.md"
FEATURES = "design/features.json"
GROUPS = (("core", "Core"), ("extension", "Extensions"), ("shared", "Shared parts"))
FOLDER = re.compile(r"_system/([a-z][a-z-]+)")
SHARED_BY = 3  # a folder is in the second picture when at least this many features name it
CARRIERS = 7  # a feature that names this many folders carries the box (sync, backup, the command line): listed, not drawn
CODE = (".dart", ".py", ".rs", ".sh", ".kt", ".swift")


def packages(root):
    """Name -> the packages of this repository it uses, the app included; from pubspec.yaml, also the optional ones."""
    found = {}
    for spec in [root / "pubspec.yaml", *sorted(root.glob("packages/*/pubspec.yaml"))]:
        text = spec.read_text(encoding="utf-8")
        name = "app" if spec.parent == root else spec.parent.name
        found[name] = sorted(set(re.findall(r"^\s+path: (?:\.\./|packages/)([a-z_]+)\s*$", text, re.M)) - {name})
    for cargo in sorted(root.glob("packages/*/Cargo.toml")):
        found.setdefault(cargo.parent.name, [])
    return found


def owner(features, path):
    """The feature a file belongs to: the longest entry of `files` that fits, a folder ends in /."""
    best, length = None, -1
    for key, feature in features.items():
        for entry in feature.get("files", []):
            if (path == entry or (entry.endswith("/") and path.startswith(entry))) and len(entry) > length:
                best, length = key, len(entry)
    return best


def places(root, features):
    """(feature, file, the folders under `_system/` it names) of each code file that names one."""
    for base in ("lib", "packages", "tool"):
        for file in sorted((root / base).rglob("*")):
            if file.suffix not in CODE or not file.is_file() or "/test/" in file.as_posix():
                continue
            path = file.relative_to(root).as_posix()
            named = set(FOLDER.findall(file.read_text(encoding="utf-8", errors="replace")))
            if named and (key := owner(features, path)):
                yield key, path, named


def folders(root, features):
    """Feature -> the folders under `_system/` that its code names."""
    found = defaultdict(set)
    for key, _, named in places(root, features):
        found[key].update(named)
    return found


def node(name):
    return re.sub(r"[^A-Za-z0-9]", "_", name)


def page(root):
    features = json.loads((root / FEATURES).read_text(encoding="utf-8"))["features"]
    uses, names = packages(root), folders(root, features)
    out = ["# The parts of Anthorum and where they meet", "",
           "Written by `python3 tool/parts_picture.py` from the code. Do not edit: run it again. "
           "A push fails when this page is older than the code.", "",
           "## Packages: who uses whom", "",
           "From the `pubspec.yaml` files. `app` is the Flutter app in `lib/`. What each package is for: "
           "[dev/packages.md](dev/packages.md).", "", "```mermaid", "flowchart TD"]
    out += [f"  {node(name)}[\"{name}\"]" for name in sorted(uses)]
    out += [f"  {node(name)} --> {node(used)}" for name in sorted(uses) for used in uses[name]]
    out += ["```", "", "## Features that work on the same folder of a box", "",
            f"A folder under `_system/` that the code of at least {SHARED_BY} features names, with those features. "
            "A change to what such a folder holds touches all of them.", "", "```mermaid", "flowchart LR"]
    carriers = sorted(key for key in names if len(names[key]) >= CARRIERS)
    shared = defaultdict(list)
    for key in sorted(set(names) - set(carriers)):
        for folder in sorted(names[key]):
            shared[folder].append(key)
    shared = {folder: keys for folder, keys in sorted(shared.items()) if len(keys) >= SHARED_BY}
    drawn = sorted({key for keys in shared.values() for key in keys})
    out += [f"  f_{node(key)}[\"{features[key]['name'].split(':')[0]}\"]" for key in drawn]
    out += [f"  d_{node(folder)}(\"_system/{folder}\")" for folder in shared]
    out += [f"  f_{node(key)} --- d_{node(folder)}" for folder, keys in shared.items() for key in keys]
    out += ["```", "", "Not drawn, because they carry every folder of a box: "
            + ", ".join(f"{features[key]['name'].split(':')[0]} ({len(names[key])} folders)" for key in carriers) + ".", ""]
    for group, title in GROUPS:
        rows = [(key, f) for key, f in features.items() if f.get("group") == group]
        out += [f"## {title} ({len(rows)})", "", "| Feature | Where | Folders of a box |", "|---|---|---|"]
        out += [f"| {f['name']} (`{key}`) | {f.get('where', '')} | {', '.join(sorted(names.get(key, ())))} |" for key, f in rows]
        out.append("")
    return "\n".join(out)


def main(argv):
    text = page(ROOT)
    target = ROOT / PAGE
    if "--check" in argv:
        if not target.exists() or target.read_text(encoding="utf-8") != text:
            print(f"{PAGE} is older than the code: python3 tool/parts_picture.py", file=sys.stderr)
            return 1
        return 0
    target.write_text(text, encoding="utf-8")
    print(f"{PAGE}: {text.count(chr(10))} lines")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
