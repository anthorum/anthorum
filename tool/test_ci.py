"""The CI helpers: no test file is lost, and no needed test is skipped."""
import re
from pathlib import Path

import ci_scope
import ci_shard
import join_coverage

ROOT = Path(__file__).resolve().parents[1]


def test_every_test_file_is_in_exactly_one_part():
    for folder, count in (("test", 5), ("packages/anthorum_core/test", 2)):
        files = [f for part in ci_shard.parts(ROOT / folder, count) for f in part]
        assert sorted(files) == sorted(p.as_posix() for p in (ROOT / folder).rglob("*_test.dart"))
        assert all(ci_shard.parts(ROOT / folder, count))


def test_picked_files_are_shared_out_and_none_is_lost():
    files = [p.as_posix() for p in sorted((ROOT / "test/sync").glob("*_test.dart"))]
    shares = ci_shard.parts("test", 3, " ".join(files))
    assert sorted(f for part in shares for f in part) == files and all(shares)


APP = {
    "packages/core/lib/core.dart": "export 'src/model.dart';\nexport 'src/other.dart' show other;\n",
    "packages/core/lib/src/model.dart": "part 'model_part.dart';\nclass Model {}\n",
    "packages/core/lib/src/model_part.dart": "part of 'model.dart';\nint _own() => 1;\n",
    "packages/core/lib/src/other.dart": "import 'web.dart' if (dart.library.io) 'disk.dart';\nint other() => 1;\n",
    "packages/core/lib/src/disk.dart": "",
    "packages/core/lib/src/more.dart": "import 'other.dart';\nextension More on int {\n  int twice() => other();\n}\n",
    "packages/core/bin/cli.dart": "import 'package:core/core.dart';\nfinal m = Model();\n",
    "packages/core/test/support/cli.dart": "const file = 'bin/cli.dart';\n",
    "packages/core/test/cli_test.dart": "import 'support/cli.dart';\n",
    "packages/core/test/lib_test.dart": "final all = Directory('lib');\n",
    "lib/view.dart": "import 'package:core/core.dart';\nfinal Model model = Model();\nfinal text = load('docs/HELP.md');\nconst folder = 'design/';\n",
    "test/view_test.dart": "import 'package:anthorum/view.dart';\n",
    "test/other_test.dart": "import 'package:core/core.dart';\nfinal x = other();\n",
    "test/scan_test.dart": "final lib = Directory('lib');\n",
    "test/word_test.dart": "const id = 'lib'; // reads 'design/screens.json'\n",
    "test/frame_test.dart": "import 'support/frame.dart';\n",
    "test/support/frame.dart": "String spec(n) => File('design/specs/${n}_dark.json').readAsStringSync();\n",
    "test/plan_test.dart": "final run = Process.run('python3', ['$root/tool/plan.py']);\n",
    "tool/plan.py": "import board\n",
    "tool/board.py": "FILE = 'docs/board.md'\n",
}


def reached(*changed):
    why, tests = ci_scope.pick(list(changed), APP)
    assert why is None
    return [t.replace("packages/core/test/", "core/").replace("test/", "").removesuffix("_test.dart") for t in tests]


def test_a_change_picks_the_tests_that_reach_it():
    # Parts, a file of exports, the command line and a test that lists its own `lib`.
    assert reached("packages/core/lib/src/model_part.dart") == ["core/cli", "core/lib", "view"]
    # Through the exports only who says a name of it; a conditional import counts.
    assert reached("packages/core/lib/src/disk.dart") == ["core/lib", "other"]
    assert reached("lib/view.dart") == ["scan", "view"]
    # A file of exports changes nothing by itself: the analysis reads all of it.
    assert reached("packages/core/lib/core.dart") == ["core/lib"]
    assert reached("test/word_test.dart") == ["word"]
    # An extension counts by its members, not by what they call.
    app = {**APP, "packages/core/lib/core.dart": "export 'src/more.dart';\n",
           "test/twice_test.dart": "import 'package:core/core.dart';\nfinal four = 2.twice();\n"}
    assert "test/twice_test.dart" in ci_scope.pick(["packages/core/lib/src/more.dart"], app)[1]
    assert "test/other_test.dart" not in ci_scope.pick(["packages/core/lib/src/more.dart"], app)[1]
    # Also a file that is gone.
    assert reached("lib/gone.dart") == ["scan"]


def test_a_change_picks_the_tests_that_name_it():
    assert reached("design/specs/a_dark.json") == ["frame"]
    assert reached("design/screens.json") == []
    assert reached("docs/HELP.md") == ["view"], "an asset of the app"
    assert reached("docs/board.md") == ["plan"], "read by a script that a script imports"
    assert reached("docs/plans/a.md", "CHANGELOG.md") == []


def test_a_file_that_anything_can_depend_on_picks_every_test():
    for path in ("pubspec.yaml", "pubspec.lock", "typst/lib.typ", "packages/anthorum_engine/src/main.rs", "tool/ci_scope.py",
                 ".github/workflows/ci.yml", ".github/actions/flutter/action.yml", "test/flutter_test_config.dart", "new/thing.x"):
        assert path in ci_scope.pick(["lib/a.dart", path], APP)[0]
    assert ci_scope.pick([], APP)[0]


def test_the_lines_for_ci():
    def lines(*changed):
        return dict(line.split("=", 1) for line in ci_scope.outputs(list(changed)))

    assert lines() == {"code": "true", "app": "all", "app_parts": "[0, 1, 2, 3, 4]", "core": "all", "core_parts": "[0, 1]"}
    assert lines("docs/plans/a.md") == {"code": "false", "app": "", "app_parts": "[]", "core": "", "core_parts": "[]"}
    one = lines("packages/anthorum_core/test/graph/voronoi_test.dart")
    assert "test/graph/voronoi_test.dart" in one["core"].split() and one["core_parts"] == "[0]" and one["app_parts"] == "[0]"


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
