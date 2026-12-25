"""The CI helpers: no test file is lost, and no needed test is skipped."""
import re
from pathlib import Path

import ci_scope
import ci_shard
import join_coverage

ROOT = Path(__file__).resolve().parents[1]


def test_every_test_file_is_in_exactly_one_part():
    for folder, count in (("test", 4), ("packages/anthorum_core/test", 2)):
        files = [f for part in ci_shard.parts(ROOT / folder, count) for f in part]
        assert sorted(files) == sorted(p.as_posix() for p in (ROOT / folder).rglob("*_test.dart"))
        assert all(ci_shard.parts(ROOT / folder, count))


def test_only_plain_text_skips_the_tests():
    assert not ci_scope.needs_code_tests(["docs/plans/a.md", "AGENTS.md", "site/hugo.toml"])
    assert ci_scope.needs_code_tests(["docs/plans/a.md", "lib/main.dart"])
    assert ci_scope.needs_code_tests(["docs/vault-format.md"])
    assert ci_scope.needs_code_tests(["design/screens.json"])
    assert ci_scope.needs_code_tests([])


def test_no_dart_test_reads_a_skipped_path():
    readers = []
    for folder in ("test", "packages"):
        for path in (ROOT / folder).rglob("*_test.dart"):
            for n, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                code = line.split("//")[0]
                if any(f"{q}{t}" in code for t in ci_scope.TEXT for q in ("'", '"', "../", "$repo/", "$root/")):
                    readers.append(f"{path.relative_to(ROOT)}:{n}: {line.strip()}")
    assert not readers, "\n".join(readers)


def test_coverage_of_two_parts_is_joined_by_line():
    a = "SF:lib/a.dart\nDA:1,0\nDA:2,3\nLF:2\nLH:1\nend_of_record\n"
    b = "SF:lib/a.dart\nDA:1,1\nDA:2,0\nLF:2\nLH:1\nend_of_record\nSF:lib/b.dart\nDA:5,0\nLF:1\nLH:0\nend_of_record\n"
    files = join_coverage.join([a, b])
    assert files == {"lib/a.dart": {1: 1, 2: 3}, "lib/b.dart": {5: 0}}
    assert join_coverage.summary(files) == "Line coverage: 66.7% (2/3)"
    assert join_coverage.join([join_coverage.lcov(files)]) == files


def test_actions_are_pinned_and_no_whole_workflow_may_write():
    github = ROOT / ".github"
    for path in [*github.glob("workflows/*.yml"), *github.glob("actions/*/action.yml")]:
        text = path.read_text(encoding="utf-8")
        for action in re.findall(r"uses: +(\S+)", text):
            assert action.startswith("./") or re.search(r"@[0-9a-f]{40}$", action), f"{path.name}: {action} needs a commit hash"
        if path.parent.name == "workflows":
            top = re.search(r"^permissions:\n((?:  .+\n)+)", text, re.M)
            assert top, f"{path.name} has no permissions"
            assert "write" not in top[1], f"{path.name}: give write to the one job that needs it"
