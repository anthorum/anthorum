#!/usr/bin/env python3
"""Take built-in extensions out of this checkout, for a build without them.

    python3 tool/leave_out.py scan news   # these two
    python3 tool/leave_out.py --all       # every extension that is a package

Takes their lines out of lib/extensions.dart and pubspec.yaml. Run
`flutter pub get` after it, then build as always. To get them back:
`git checkout lib/extensions.dart pubspec.yaml pubspec.lock`.
"""
import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def packages(root=ROOT):
    """{extension id: (its package, its class)} of the extensions in this build."""
    found = {}
    for package in re.findall(r"^import 'package:(\w+)/\1\.dart';", (root / "lib/extensions.dart").read_text(encoding="utf-8"), re.M):
        code = (root / f"packages/{package}/lib/{package}.dart").read_text(encoding="utf-8")
        name = re.search(r"class (\w+) extends AppExtension", code)
        found[re.search(r"String get id => '([\w-]+)'", code)[1]] = (package, name[1])
    return found


def take(text, pattern, what):
    text, n = re.subn(pattern, "", text, flags=re.M)
    if n != 1:
        raise SystemExit(f"{what}: found {n} times, expected once")
    return text


def leave_out(ids, root=ROOT):
    here = packages(root)
    if unknown := sorted(set(ids) - set(here)):
        raise SystemExit(f"not a package in this build: {', '.join(unknown)}. There are: {', '.join(here)}")
    registry, pubspec = root / "lib/extensions.dart", root / "pubspec.yaml"
    dart, yaml = registry.read_text(encoding="utf-8"), pubspec.read_text(encoding="utf-8")
    for package, name in (here[id] for id in ids):
        dart = take(dart, rf"^import 'package:{package}/{package}\.dart';\n", f"the import of {package}")
        dart = take(dart, rf"^  {name}\(\),\n", f"{name}() in the list")
        yaml = take(yaml, rf"^  {package}:\n    path: .*\n", f"{package} in pubspec.yaml")
    registry.write_text(dart, encoding="utf-8")
    pubspec.write_text(yaml, encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("ids", nargs="*", help="ids of the extensions, as in lib/extensions.dart")
    parser.add_argument("--all", action="store_true", help="every one that is a package")
    args = parser.parse_args()
    ids = list(packages()) if args.all else list(dict.fromkeys(args.ids))
    if not ids:
        parser.error("name an extension, or --all")
    leave_out(ids)
    print(f"Left out: {', '.join(ids)}. Now run: flutter pub get")


if __name__ == "__main__":
    sys.exit(main())
