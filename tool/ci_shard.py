#!/usr/bin/env python3
"""Print the test files of one CI part.

    python3 tool/ci_shard.py DIR PART PARTS     # PART counts from 0

Whole files, not single tests: `flutter test --total-shards` makes every part
compile every file. Every file lands in exactly one part, a new file without
being listed anywhere, and all machines get the same answer.
"""
import re
import sys
from pathlib import Path

# Seconds that a file takes beyond what its number of tests says, from CI logs.
# Only a balance hint: a missing or wrong entry never drops a test.
SLOW = {
    "publish_15k_test.dart": 60,
    "nextcloud_state_test.dart": 20,
    "nextcloud_transfer_test.dart": 15,
    "enrich_flow_test.dart": 31,
    "mcp_save_conversation_test.dart": 70,
    "mcp_records_test.dart": 25,
    "mcp_protocol_test.dart": 22,
    "mcp_health_report_test.dart": 15,
    "mcp_notes_test.dart": 12,
    "share_cli_test.dart": 38,
    "session_log_test.dart": 37,
    "cli_test.dart": 33,
    "vault_health_cli_test.dart": 40,
    "migrate_mentions_cli_test.dart": 22,
    "agent_memory_cli_test.dart": 18,
    "cluster_cli_test.dart": 27,
    "graph_explore_test.dart": 23,
    "cluster_diff_test.dart": 20,
    "pack_build_cli_test.dart": 17,
    "heal_cli_test.dart": 15,
    "eval_links_test.dart": 14,
}


def weight(path):
    tests = len(re.findall(r"\btest(?:Widgets)?\(", path.read_text(encoding="utf-8")))
    return 2 + 0.1 * tests + SLOW.get(path.name, 0)


def parts(folder, count):
    """The files, heaviest first, each into the part with the least work so far."""
    out = [[0.0, []] for _ in range(count)]
    files = sorted(Path(folder).rglob("*_test.dart"), key=lambda p: (-weight(p), p.as_posix()))
    for path in files:
        part = min(out, key=lambda p: p[0])
        part[0] += weight(path)
        part[1].append(path.as_posix())
    return [sorted(files) for _, files in out]


if __name__ == "__main__":
    folder, part, count = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
    print("\n".join(parts(folder, count)[part]))
