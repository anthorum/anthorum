#!/usr/bin/env python3
"""Print the test files of one CI part.

    python3 tool/ci_shard.py DIR PART PARTS     # PART counts from 0

The variable FILES names the files that ci_scope.py picked, or `all` (also when it is not set).

Whole files, not single tests: `flutter test --total-shards` makes every part
compile every file. Every file lands in exactly one part, a new file without
being listed anywhere, and all machines get the same answer.
"""
import os
import re
import sys
from pathlib import Path

# Seconds that a file takes beyond what its number of tests says, from CI logs.
# Only a balance hint: a missing or wrong entry never drops a test.
SLOW = {
    "publish_15k_test.dart": 60,
    "nextcloud_state_test.dart": 20,
    "random_devices_test.dart": 25,
    "nextcloud_transfer_test.dart": 15,
    "enrich_flow_test.dart": 31,
    "downloaded_cli_test.dart": 30,
    "facts_parallel_test.dart": 14,
    "part_of_mixed_test.dart": 11,
    "newcomer_jobs_test.dart": 55,
}


def weight(path):
    tests = len(re.findall(r"\btest(?:Widgets)?\(", path.read_text(encoding="utf-8")))
    return 2 + 0.1 * tests + SLOW.get(path.name, 0)


def parts(folder, count, picked="all"):
    """The files (all of them, or the [picked] ones), heaviest first, each into the part with the least work so far."""
    out = [[0.0, []] for _ in range(count)]
    files = Path(folder).rglob("*_test.dart") if picked == "all" else map(Path, picked.split())
    files = sorted(files, key=lambda p: (-weight(p), p.as_posix()))
    for path in files:
        part = min(out, key=lambda p: p[0])
        part[0] += weight(path)
        part[1].append(path.as_posix())
    return [sorted(files) for _, files in out]


if __name__ == "__main__":
    folder, part, count = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
    print("\n".join(parts(folder, count, os.environ.get("FILES", "all"))[part]))
