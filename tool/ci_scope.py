#!/usr/bin/env python3
"""Say whether a change needs the app and core tests: prints `code=true|false`.

    git diff --name-only BASE HEAD | python3 tool/ci_scope.py

False only when every changed file is text that no Dart test, analysis or build
reads. Anything unknown, and an empty list, counts as code. Tests do read parts
of docs/ (vault-format, mcp, ontology, adr, fonts, ...), design/ and skills/,
so those are code. test_ci_scope.py fails when a test starts to read one of
the paths below.
"""
import sys

TEXT = (
    "docs/articles/",
    "docs/audits/",
    "docs/dev/",
    "docs/incident-notes/",
    "docs/plans/",
    "docs/research/",
    "docs/roadmap/",
    "docs/thesis/",
    "docs/ROADMAP.md",
    "site/",
    "AGENTS.md",
    "CLAUDE.md",
)


def needs_code_tests(files):
    return not files or not all(f.startswith(TEXT) for f in files)


if __name__ == "__main__":
    changed = [line.strip() for line in sys.stdin if line.strip()]
    print(f"code={'true' if needs_code_tests(changed) else 'false'}")
