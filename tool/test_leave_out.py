import re
import shutil

import pytest

from leave_out import ROOT, leave_out, packages, tests


@pytest.fixture
def copy(tmp_path):
    (tmp_path / "lib").mkdir()
    for file in ("lib/extensions.dart", "pubspec.yaml"):
        shutil.copy(ROOT / file, tmp_path / file)
    for package, _ in packages().values():
        folder = tmp_path / f"packages/{package}/lib"
        folder.mkdir(parents=True)
        shutil.copy(ROOT / f"packages/{package}/lib/{package}.dart", folder)
    return tmp_path


def test_every_packaged_extension_is_in_the_build():
    names = re.search(r"packagedExtensions = \{(.*?)\}", (ROOT / "lib/extensions.dart").read_text(), re.S)[1]
    # The repo map is a part of Developer, which stays: it has no id of its own.
    assert set(packages()) == set(re.findall(r"'([\w-]+)'", names)) | {"repo-map"}


def test_only_the_named_one_goes(copy):
    leave_out(["news"], copy)
    assert set(packages(copy)) == set(packages()) - {"news"}
    assert "NewsExtension" not in (copy / "lib/extensions.dart").read_text()
    assert "anthorum_news" not in (copy / "pubspec.yaml").read_text()
    assert "anthorum_flashcards:" in (copy / "pubspec.yaml").read_text()


def test_a_part_of_an_extension_goes_too(copy):
    leave_out(["repo-map"], copy)
    dart = (copy / "lib/extensions.dart").read_text()
    assert "RepoMapExtension" not in dart and "repoMapParts" in dart
    assert "anthorum_repo_map" not in dart + (copy / "pubspec.yaml").read_text()


def test_all_can_go(copy):
    leave_out(list(packages(copy)), copy)
    assert packages(copy) == {}


def test_tests_of_what_is_left_out_go_too(copy):
    (copy / "test/support").mkdir(parents=True)
    (copy / "test/support/map.dart").write_text("import 'package:anthorum_repo_map/anthorum_repo_map.dart';\n")
    (copy / "test/map_test.dart").write_text("import 'support/map.dart';\n")
    (copy / "integration_test").mkdir()
    (copy / "integration_test/walk_test.dart").write_text("import '../test/support/map.dart';\n")
    (copy / "test/walk_test.dart").write_text("import '../integration_test/walk_test.dart' as walk;\n")
    (copy / "test/other_test.dart").write_text("import 'package:anthorum/main.dart';\n")
    assert tests(copy) == ["test/map_test.dart", "test/other_test.dart", "test/walk_test.dart"]
    leave_out(["repo-map"], copy)
    assert tests(copy) == ["test/other_test.dart"]


def test_an_unknown_name_changes_nothing(copy):
    before = (copy / "pubspec.yaml").read_text()
    with pytest.raises(SystemExit, match="nothing"):
        leave_out(["news", "nothing"], copy)
    assert (copy / "pubspec.yaml").read_text() == before
