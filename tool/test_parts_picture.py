import importlib.util
import json
from pathlib import Path

spec = importlib.util.spec_from_file_location("parts_picture", Path(__file__).with_name("parts_picture.py"))
parts = importlib.util.module_from_spec(spec)
spec.loader.exec_module(parts)


def repo(root, features):
    (root / "design").mkdir()
    (root / "design/features.json").write_text(json.dumps({"features": features}))
    (root / "pubspec.yaml").write_text("name: app\ndependencies:\n  one:\n    path: packages/one\n")
    for name, uses in (("one", "  two:\n    path: ../two\n"), ("two", "")):
        (root / f"packages/{name}/lib").mkdir(parents=True)
        (root / f"packages/{name}/pubspec.yaml").write_text(f"name: {name}\ndependencies:\n{uses}")
    (root / "lib").mkdir()
    (root / "tool").mkdir()


def feature(name, group, files):
    return {"name": name, "group": group, "where": "More", "files": files}


def test_the_picture_follows_the_packages_and_the_folders_the_code_names(tmp_path):
    names = {k: feature(k.title(), "core", [f"lib/{k}.dart"]) for k in ("a", "b", "c")}
    names["sync"] = feature("Sync", "shared", ["lib/sync.dart"])
    repo(tmp_path, names)
    for key in "abc":
        (tmp_path / f"lib/{key}.dart").write_text("const where = '_system/answers/x.jsonl';")
    (tmp_path / "lib/a.dart").write_text("const where = '_system/answers/x.jsonl'; const own = '_system/only-mine';")
    (tmp_path / "lib/sync.dart").write_text(" ".join(f"'_system/f{n}'" for n in "abcdefg") + " '_system/answers'")
    assert parts.packages(tmp_path) == {"app": ["one"], "one": ["two"], "two": []}
    text = parts.page(tmp_path)
    assert "  app --> one\n  one --> two\n" in text
    assert '  d_answers("_system/answers")' in text and "only-mine" not in text.split("## Core")[0]
    assert text.count(" --- d_answers") == 3, "the three features, not the one that carries every folder"
    assert "Not drawn, because they carry every folder of a box: Sync (8 folders)." in text
    assert "| A (`a`) | More | answers, only-mine |" in text and "## Shared parts (1)" in text


def test_an_old_page_fails_the_check(tmp_path, monkeypatch):
    repo(tmp_path, {"a": feature("A", "core", ["lib/a.dart"])})
    (tmp_path / "docs").mkdir()
    monkeypatch.setattr(parts, "ROOT", tmp_path)
    assert parts.main(["--check"]) == 1
    assert parts.main([]) == 0 and parts.main(["--check"]) == 0
    (tmp_path / "design/features.json").write_text(json.dumps({"features": {"b": feature("B", "core", [])}}))
    assert parts.main(["--check"]) == 1
