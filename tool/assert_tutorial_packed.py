#!/usr/bin/env python3
"""Fail when a built APK or app bundle lacks a file of the tutorial.

    python3 tool/assert_tutorial_packed.py build/app/outputs/flutter-apk/app-release.apk

Android's packager drops folders that start with "_" unless
android/app/build.gradle.kts says otherwise. Tests read the files from disk,
so only the finished package shows it.
"""

import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TUTORIAL = "assets/sample_vault"


def missing(package: Path, root: Path = ROOT) -> list[str]:
    with zipfile.ZipFile(package) as archive:
        packed = {
            name.split("flutter_assets/", 1)[1]
            for name in archive.namelist()
            if "flutter_assets/" in name
        }
    files = sorted(
        path.relative_to(root).as_posix()
        for path in (root / TUTORIAL).rglob("*")
        if path.is_file() and not path.name.startswith(".")
    )
    if not files:
        raise SystemExit(f"no files in {TUTORIAL}")
    return [path for path in files if path not in packed]


if __name__ == "__main__":
    lost = missing(Path(sys.argv[1]))
    if lost:
        print(f"{len(lost)} tutorial files are not in {sys.argv[1]}:")
        print("\n".join(lost))
        raise SystemExit(1)
    print("tutorial complete")
