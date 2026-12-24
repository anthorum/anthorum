import zipfile

import assert_tutorial_packed as check


def test_lists_the_files_a_package_lost(tmp_path):
    names = ["notes/start-here.typ", "_system/favorites.json"]
    for name in names:
        path = tmp_path / check.TUTORIAL / name
        path.parent.mkdir(parents=True)
        path.write_text("x")
    for package, prefix in (("a.apk", "assets"), ("a.aab", "base/assets")):
        full = tmp_path / package
        with zipfile.ZipFile(full, "w") as archive:
            for name in names:
                archive.writestr(f"{prefix}/flutter_assets/{check.TUTORIAL}/{name}", "x")
        assert check.missing(full, tmp_path) == []

    lost = tmp_path / "lost.apk"
    with zipfile.ZipFile(lost, "w") as archive:
        archive.writestr(f"assets/flutter_assets/{check.TUTORIAL}/{names[0]}", "x")
    assert check.missing(lost, tmp_path) == [f"{check.TUTORIAL}/{names[1]}"]
