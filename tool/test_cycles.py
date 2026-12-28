"""The import check: no cycles, no upward imports, and the biggest library may only get smaller."""
import subprocess

import cycles
from cycles import Graph, problems

CLEAN = {
    "lib/models.dart": "class M {}\n",
    "lib/ai/ask.dart": "import '../models.dart';\n",
    "lib/widgets/card.dart": "import 'package:anthorum/ai/ask.dart';\n",
    "lib/table/grid.dart": "import '../widgets/card.dart';\n",
    "lib/app_mobile.dart": "import 'widgets/card.dart';\npart 'app_mobile/flow.dart';\n" + "//\n" * 50,
    "lib/app_mobile/flow.dart": "part of '../app_mobile.dart';\n",
}


def changed(**files):
    return Graph(CLEAN | {k.replace("__", "/") + ".dart": v for k, v in files.items()})


def only(found):
    [message] = found
    return message


def test_a_clean_tree_has_nothing_and_equals_itself():
    g = Graph(CLEAN)
    assert not (g.cycles or g.pairs or g.upward or g.unplaced)
    assert problems(g, g) == []


def test_parts_count_as_their_library():
    g = Graph(CLEAN)
    assert g.biggest() == [("lib/app_mobile.dart", 53)]
    assert "lib/app_mobile/flow.dart" not in g.lines


def test_a_comment_for_the_screen_lists_is_no_line():
    marked = CLEAN | {"lib/app_mobile.dart": CLEAN["lib/app_mobile.dart"] + "  // Surface: moreHelp\n// Frame: a\n"}
    assert Graph(marked).biggest() == Graph(CLEAN).biggest()


def test_a_new_upward_import_fails():
    g = changed(lib__ai__ask="import '../app_mobile.dart' as app;\n")
    assert g.upward == {("lib/ai/ask.dart", "lib/app_mobile.dart")}
    assert any(p.startswith("Upward imports: 1, must be 0") and "lib/ai/ask.dart -> lib/app_mobile.dart" in p
               for p in problems(g, Graph(CLEAN)))


def test_the_longest_name_gives_the_layer():
    assert cycles.place("lib/pdf/pdf_reader_screen.dart") > cycles.place("lib/pdf/other.dart")


def test_a_file_cycle_and_a_bigger_one_fail():
    two = changed(lib__widgets__card="import 'b.dart';\n", lib__widgets__b="export 'card.dart';\n")
    assert two.cycles == [["lib/widgets/b.dart", "lib/widgets/card.dart"]]
    assert "Imports inside file cycles: 2, must be 0" in only(problems(two, Graph(CLEAN)))
    three = changed(lib__widgets__card="import 'b.dart';\n", lib__widgets__b="export 'card.dart';\nimport 'c.dart';\n",
                    lib__widgets__c="import 'card.dart';\n")
    # An old cycle is no excuse for one.
    assert "4, must be 0" in only(problems(three, two))
    assert "2, must be 0" in only(problems(two, three))


def test_a_folder_cycle_without_a_file_cycle_fails():
    g = changed(lib__widgets__other="import '../table/cell.dart';\n", lib__table__cell="")
    assert not g.cycles
    assert g.pairs == {("lib/table", "lib/widgets"): (1, 1)}
    assert "lib/table <-> lib/widgets" in only(problems(g, Graph(CLEAN)))


def test_a_larger_biggest_library_fails_but_others_may_grow():
    assert "53 lines before" in only(problems(changed(lib__app_mobile__flow="part of '../app_mobile.dart';\n//\n"),
                                              Graph(CLEAN)))
    assert problems(changed(lib__models="//\n" * 40), Graph(CLEAN)) == []


def test_a_new_file_needs_a_layer_once():
    g = changed(lib__brand_new="")
    assert "lib/brand_new.dart has no layer" in only(problems(g, Graph(CLEAN)))
    assert problems(g, g) == []


def test_conditional_imports_packages_and_generated_files():
    g = Graph({
        "packages/a/lib/a.dart": "import 'x.dart'\n    if (dart.library.io) 'y.dart';\n",
        "packages/a/lib/x.dart": "import 'dart:io';\nimport 'package:other/other.dart';\n",
        "packages/a/lib/y.dart": "import 'package:a/a.dart';\n",
        "packages/a/lib/z.g.dart": "import 'a.dart';\n",
    })
    assert g.cycles == [["packages/a/lib/a.dart", "packages/a/lib/y.dart"]]
    assert ("packages/a/lib/a.dart", "packages/a/lib/x.dart") in g.imports
    assert "packages/a/lib/z.g.dart" not in g.lines


def test_a_commit_and_the_files_on_disk_read_the_same(tmp_path):
    def git(*args):
        subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.com", *args],
                       cwd=tmp_path, check=True, capture_output=True)
    for name, text in (CLEAN | {"packages/a/lib/a.dart": "", "packages/a/test/a_test.dart": ""}).items():
        (tmp_path / name).parent.mkdir(parents=True, exist_ok=True)
        (tmp_path / name).write_text(text)
    git("init", "-q")
    git("add", ".")
    git("commit", "-qm", "x")
    disk = cycles.from_disk(tmp_path)
    assert disk == cycles.from_commit("HEAD", tmp_path) and "packages/a/test/a_test.dart" not in disk


def test_the_report_reads_this_repository():
    g = Graph(cycles.from_disk())
    assert len(g.imports) > 1000
    assert g.biggest()[0][0] in cycles.report(g)


def test_this_repository_has_no_cycles_and_no_upward_imports():
    g = Graph(cycles.from_disk())
    assert problems(g, g) == []
