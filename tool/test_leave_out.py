import re
import shutil

import pytest

from leave_out import ROOT, leave_out, packages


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
    assert set(packages()) == set(re.findall(r"'([\w-]+)'", names))


def test_only_the_named_one_goes(copy):
    leave_out(["news"], copy)
    assert set(packages(copy)) == set(packages()) - {"news"}
    assert "NewsExtension" not in (copy / "lib/extensions.dart").read_text()
    assert "anthorum_news" not in (copy / "pubspec.yaml").read_text()
    assert "anthorum_flashcards:" in (copy / "pubspec.yaml").read_text()


def test_an_unknown_name_changes_nothing(copy):
    before = (copy / "pubspec.yaml").read_text()
    with pytest.raises(SystemExit, match="olt"):
        leave_out(["news", "olt"], copy)
    assert (copy / "pubspec.yaml").read_text() == before
