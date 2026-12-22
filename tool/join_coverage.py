#!/usr/bin/env python3
"""Join the coverage files of the CI parts into one, and print the total.

    python3 tool/join_coverage.py part-*/lcov.info > lcov.info

A line counts as covered when any part ran it. The total goes to stderr and
to the GitHub run summary.
"""
import os
import sys


def join(texts):
    """{source file: {line: hits}} over all parts."""
    files = {}
    for text in texts:
        lines = {}
        for row in text.splitlines():
            if row.startswith("SF:"):
                lines = files.setdefault(row[3:], {})
            elif row.startswith("DA:"):
                line, hits = row[3:].split(",")[:2]
                lines[int(line)] = lines.get(int(line), 0) + int(hits)
    return files


def lcov(files):
    out = []
    for name, lines in sorted(files.items()):
        out.append(f"SF:{name}")
        out += [f"DA:{n},{hits}" for n, hits in sorted(lines.items())]
        out += [f"LF:{len(lines)}", f"LH:{sum(h > 0 for h in lines.values())}", "end_of_record"]
    return "\n".join(out) + "\n"


def summary(files):
    found = sum(map(len, files.values()))
    hit = sum(h > 0 for lines in files.values() for h in lines.values())
    return f"Line coverage: {100 * hit / max(found, 1):.1f}% ({hit}/{found})"


if __name__ == "__main__":
    joined = join(open(path, encoding="utf-8").read() for path in sys.argv[1:])
    print(lcov(joined), end="")
    print(summary(joined), file=sys.stderr)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as f:
            f.write(summary(joined) + "\n")
