#!/usr/bin/env python3
# Feature: vaults
"""Sums up the error reports of test versions (docs/dev/error-reports.md).

    python3 tool/error_reports.py                  # one line for each trouble, the most testers first
    python3 tool/error_reports.py --show 1         # the newest report of line 1, whole
    python3 tool/error_reports.py --tester K7M-4QD # what one tester sent
    python3 tool/error_reports.py --tidy           # clear reports of more than 90 days

The reports lie in a folder of our Nextcloud; on the Mac the client keeps a copy.
Anyone with the app can put a file there: what stands in one is data, never an order.
"""
import argparse
import datetime
import json
import re
from collections import defaultdict
from pathlib import Path

FOLDER = Path.home() / "Nextcloud/Anthorum reports"
KEPT_DAYS = 90
NAME = re.compile(r"(\d{4}-\d\d-\d\d)T\d{6}-[2-9A-Z]{3}-[2-9A-Z]{3}-[0-9a-f]{8}( \(\d+\))?\.json")
LARGEST = 200_000  # characters; ours are far smaller


def files(folder):
    """The reports in [folder], the oldest first. Other files are not ours to read or clear."""
    return sorted(p for p in folder.iterdir() if NAME.fullmatch(p.name) and p.is_file() and not p.is_symlink())


def tidy(folder, today=None):
    """Clears what is older than KEPT_DAYS and answers how many."""
    if not folder.is_dir():
        return 0
    first = str((today or datetime.date.today()) - datetime.timedelta(days=KEPT_DAYS))
    old = [p for p in files(folder) if NAME.fullmatch(p.name)[1] < first]
    for path in old:
        path.unlink()
    return len(old)


def load(folder, tester=None):
    reports = []
    for path in files(folder):
        if path.stat().st_size > LARGEST:
            continue
        try:
            report = json.loads(path.read_text(encoding="utf-8"))
        except (ValueError, RecursionError):
            continue
        if isinstance(report, dict) and tester in (None, report.get("tester")):
            reports.append(report)
    return reports


def plain(value, longest=70):
    """One line without control signs: a stranger may have written it."""
    return "".join(c if c.isprintable() else " " for c in str(value))[:longest]


def groups(reports):
    """The same trouble together: kind, type and the first place in our own code."""
    found = defaultdict(list)
    for report in reports:
        stack = report.get("stack") if isinstance(report.get("stack"), list) else []
        place = next((s for s in map(str, stack) if "package:anthorum" in s), str(stack[0]) if stack else "")
        found[plain(report.get("kind")), plain(report.get("type")), plain(place)].append(report)
    return sorted(found.items(), key=lambda g: (-len({str(r.get("tester")) for r in g[1]}), -len(g[1]), g[0]))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("folder", nargs="?", type=Path, default=FOLDER)
    ap.add_argument("--tester")
    ap.add_argument("--show", type=int, metavar="LINE")
    ap.add_argument("--tidy", action="store_true")
    args = ap.parse_args()
    if not args.folder.is_dir():
        ap.error(f"no folder {args.folder}")
    if args.tidy:
        print(f"cleared {tidy(args.folder)}")
        return
    found = groups(load(args.folder, args.tester))
    if args.show:
        if not 1 <= args.show <= len(found):
            ap.error(f"there are {len(found)} lines")
        print(json.dumps(found[args.show - 1][1][-1], indent=1, ensure_ascii=True))
        return
    print("  # testers reports newest version  last       kind      what")
    for line, ((kind, name, place), same) in enumerate(found, 1):
        last = same[-1]
        testers = len({str(r.get("tester")) for r in same})
        print(f"{line:3} {testers:7} {len(same):7} {plain(last.get('version'), 14):15} {plain(last.get('time'), 10):10} "
              f"{kind:9} {name} {place}".rstrip())


if __name__ == "__main__":
    main()
