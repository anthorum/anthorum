#!/usr/bin/env python3
"""Says when this session's conversation got long (FAST.25). Prints nothing below the limit.

    python3 tool/thread_size.py          # from a tool: finds the log by $CLAUDE_CODE_SESSION_ID
    python3 tool/thread_size.py --hook   # as a Claude Code hook: the log's path is on standard input

Every step sends the whole conversation again, so a long thread is the biggest cost. The
line comes once per 50,000 tokens. A cloud session has no log here; tool/pr_notes.py reminds there.
"""
import json
import os
import sys
import tempfile
from pathlib import Path

LIMIT, STEP = 150_000, 50_000


def size(log):
    """The tokens of the last step of the main conversation, read from the end of the log."""
    with open(log, "rb") as file:
        file.seek(0, 2)
        file.seek(max(0, file.tell() - 2_000_000))
        lines = file.read().decode("utf-8", "replace").splitlines()
    for line in reversed(lines):
        try:
            row = json.loads(line)
        except ValueError:
            continue
        used = (row.get("message") or {}).get("usage") if isinstance(row, dict) and row.get("type") == "assistant" \
            and not row.get("isSidechain") else None
        if used:
            return sum(used.get(k) or 0 for k in ("input_tokens", "cache_creation_input_tokens",
                                                  "cache_read_input_tokens"))
    return 0


def reminder(log, marks=None):
    """The line to show, or None: below the limit, or already said for this size."""
    tokens = size(log)
    if tokens < LIMIT:
        return None
    mark = Path(marks or tempfile.gettempdir()) / f"anthorum-thread-{Path(log).stem}-{tokens // STEP}"
    if mark.exists():
        return None
    mark.touch()
    return (f"This conversation is {tokens:,} tokens long, and every step sends all of it again. Finish the task in "
            "hand, write the state down (plan, pull request, handoff) and go on in a new session "
            "(docs/dev/workers.md).")


def main():
    hook = json.load(sys.stdin) if "--hook" in sys.argv else {}
    log = hook.get("transcript_path")
    if not log:
        home = Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude")
        name = os.environ.get("CLAUDE_CODE_SESSION_ID")
        log = next(iter(home.glob(f"projects/*/{name}.jsonl")), None) if name else None
    line = reminder(log) if log and Path(log).is_file() else None
    if line and hook:
        print(json.dumps({"hookSpecificOutput": {"hookEventName": hook["hook_event_name"],
                                                 "additionalContext": line}}))
    elif line:
        print(line)


if __name__ == "__main__":
    main()
