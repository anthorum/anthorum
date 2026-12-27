#!/usr/bin/env python3
"""What agent sessions really used: our tools, their steps and their tokens (FAST.15).

    python3 tool/agent_use.py                      # this Mac's sessions about this repository
    python3 tool/agent_use.py --since 2026-12-22 --config ~/.claude ~/.claude-personal
    python3 tool/agent_use.py --files page1.json   # saved pages of a cloud session's events

Reads the session logs Claude Code keeps, and prints counts only: never a prompt, an
answer or a file's text. One line per tool: sessions that used it, calls, share of sessions.
"""
import argparse
import json
import re
from collections import Counter
from pathlib import Path

# The first pattern that fits a command names it. Order matters: `explore.sh --recall` is not the map.
# Every pattern starts where the command starts: a text that only names a tool is no use of it.
RUN = r"^\s*(?:\w+=\S*\s+)*(?:time\s+)?(?:(?:python3?|bash|sh)\s+)?['\"]?(?:\S*/)?"
VAULT = r"^mcp__\w*(anthorum|tylog)\w*__"
TOOLS = [
    ("tests for a change", RUN + r"explore\.sh['\"]? --tests"),
    ("decisions: recall", RUN + rf"(explore\.sh['\"]? --recall|anthorum recall)|{VAULT}recall"),
    ("decisions: remember", RUN + rf"(explore\.sh['\"]? --remember|anthorum facts \S+ propose)|{VAULT}remember"),
    ("repo map", RUN + rf"(explore\.sh|anthorum explore)|{VAULT}explore"),
    ("brief", RUN + r"brief\.py"),
    ("roadmap next/show", RUN + r"roadmap\.py['\"]? (next|show)"),
    ("quiet run", RUN + r"quiet\.sh"),
    ("worker", RUN + r"worker\.py"),
    ("vault by MCP or CLI", RUN + rf"anthorum (call|read|search|list)|{VAULT}"),
    # Behind a pipe they only shorten another command's output.
    ("grep and find", RUN + r"(rg|grep|find|git grep)\s|^(Grep|Glob) "),
    ("read a file", r"^Read |" + RUN + r"(cat|sed -n|head|tail)\s"),
]
HERE = re.compile(r"<<-?\s*(['\"]?)(\w+)\1.*?^\s*\2\s*$", re.S | re.M)


def messages(lines):
    """Every assistant message in a log line or in a saved page of cloud events."""
    def walk(x):
        if isinstance(x, dict):
            if x.get("role") == "assistant" and isinstance(x.get("content"), list):
                yield x
                return
            for v in x.values():
                yield from walk(v)
        elif isinstance(x, list):
            for v in x:
                yield from walk(v)
    for line in lines:
        try:
            yield from walk(json.loads(line))
        except ValueError:
            continue


def tools(message):
    """The tools each call of a message used: a shell line can use several, one per command in it."""
    for part in message["content"]:
        if isinstance(part, dict) and part.get("type") == "tool_use":
            given = part.get("input") or {}
            pieces = [f"{part['name']} {json.dumps(given)}"] if part["name"] != "Bash" else \
                re.split(r"&&|\|\||;|\n|[$<>]?\(", HERE.sub("", str(given.get("command"))))
            yield {next((n for n, pattern in TOOLS if re.search(pattern, piece)), "other") for piece in pieces}


def measure(lines):
    """One session: calls per tool, steps, the longest conversation, tokens read and written."""
    used, steps = Counter(), {}
    for m in messages(lines):
        for names in tools(m):
            used.update(names)
        steps[m.get("id")] = m.get("usage") or steps.get(m.get("id")) or {}
    size = [sum(u.get(k) or 0 for k in ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"))
            for u in steps.values()]
    return {"used": used, "steps": len(steps), "peak": max(size, default=0), "read": sum(size),
            "wrote": sum(u.get("output_tokens") or 0 for u in steps.values())}


def table(sessions):
    """The counts as text."""
    n = len(sessions)
    if not n:
        return "No sessions found."
    peaks = sorted(s["peak"] for s in sessions)
    out = [f"{n} sessions, {sum(s['steps'] for s in sessions)} steps, "
           f"{sum(s['read'] for s in sessions) / 1e6:.1f} M tokens read, "
           f"{sum(s['wrote'] for s in sessions) / 1e6:.2f} M written",
           f"Longest conversation: median {peaks[n // 2]:,}, biggest {peaks[-1]:,}, "
           f"over 150,000: {sum(p > 150_000 for p in peaks)} of {n}", "",
           "| Tool | Sessions | Calls |", "|---|---|---|"]
    for name in [t[0] for t in TOOLS]:
        by = [s["used"][name] for s in sessions if s["used"][name]]
        out.append(f"| {name} | {len(by)} of {n} | {sum(by)} |")
    return "\n".join(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--since", default=None, help="first day, YYYY-MM-DD (by the log's last change); default: the last 7 days")
    ap.add_argument("--project", nargs="*", default=["anthorum", "typstseq"],
                    help="parts of the project folder's name, upper or lower case")
    ap.add_argument("--config", nargs="*", default=["~/.claude", "~/.claude-personal"])
    ap.add_argument("--files", nargs="*", help="these logs instead, each one session")
    args = ap.parse_args()
    if args.files:
        logs = [Path(f) for f in args.files]
    else:
        import datetime
        day = datetime.datetime.fromisoformat(args.since) if args.since else \
            datetime.datetime.now() - datetime.timedelta(days=7)
        first = day.timestamp()
        logs = [f for c in args.config for f in Path(c).expanduser().glob("projects/*/*.jsonl")
                if any(p.lower() in f.parent.name.lower() for p in args.project) and f.stat().st_mtime >= first]
    sessions = [measure(f.read_text(encoding="utf-8", errors="replace").splitlines()) for f in logs]
    print(table([s for s in sessions if s["steps"]]))


if __name__ == "__main__":
    main()
