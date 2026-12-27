#!/usr/bin/env python3
"""Take built-in extensions out of this checkout, for a build without them.

    python3 tool/leave_out.py scan news   # these two
    python3 tool/leave_out.py --all       # every extension that is a package
    flutter test $(python3 tool/leave_out.py --tests)  # the tests such a build can run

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
        name = re.search(r"class (\w+) extends (?:AppExtension|RepoMapPart)\b", code)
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
        dart = take(dart, rf"^  {name}\(\),\n|(?<=\[){name}\(\)(?=\];)", f"{name}() in the list")
        yaml = take(yaml, rf"^  - packages/{package}\n", f"{package} in the workspace of pubspec.yaml")
        yaml = take(yaml, rf"^  {package}:\n    path: .*\n", f"{package} in pubspec.yaml")
    registry.write_text(dart, encoding="utf-8")
    pubspec.write_text(yaml, encoding="utf-8")


def tests(root=ROOT):
    """The test files that import no package this checkout has left out, not even through a helper."""
    here = set(re.findall(r"^  (\w+):$", (root / "pubspec.yaml").read_text(encoding="utf-8"), re.M))
    gone = {p.name for p in (root / "packages").iterdir()} - here
    uses, needs = {}, {}
    # A test can run one of integration_test/, which then needs the packages too.
    for file in (f for folder in ("test", "integration_test") for f in (root / folder).rglob("*.dart")):
        found = re.findall(r"^(?:import|export|part) '([^']+)'", file.read_text(encoding="utf-8"), re.M)
        needs[file] = any(uri.startswith(f"package:{name}/") for uri in found for name in gone)
        uses[file] = [(file.parent / uri).resolve() for uri in found if ":" not in uri]

    def left_out(file, seen):
        if file in seen or file not in needs:
            return False
        seen.add(file)
        return needs[file] or any(left_out(other, seen) for other in uses[file])

    return sorted(str(f.relative_to(root)) for f in needs
                  if (root / "test") in f.parents and f.name.endswith("_test.dart") and not left_out(f, set()))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("ids", nargs="*", help="ids of the extensions, as in lib/extensions.dart; repo-map is a part of Developer")
    parser.add_argument("--all", action="store_true", help="every one that is a package")
    parser.add_argument("--tests", action="store_true", help="print the test files that this checkout can run")
    args = parser.parse_args()
    if args.tests:
        print("\n".join(tests()))
        return
    ids = list(packages()) if args.all else list(dict.fromkeys(args.ids))
    if not ids:
        parser.error("name an extension, or --all")
    leave_out(ids)
    print(f"Left out: {', '.join(ids)}. Now run: flutter pub get")


if __name__ == "__main__":
    sys.exit(main())
