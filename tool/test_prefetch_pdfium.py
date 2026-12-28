"""The PDF library of a release is the one that was looked at, downloaded now or there already."""
import hashlib
import re
import subprocess
import tarfile
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "tool/prefetch_pdfium.sh"


@pytest.fixture
def fetch(tmp_path):
    """Runs a copy of the script that expects the library "good"; the server has `served`."""
    (tmp_path / "lib").mkdir()
    archive, library = tmp_path / "served.tgz", tmp_path / "lib/libpdfium.so"

    def pack(text):
        library.write_text(text)
        with tarfile.open(archive, "w:gz") as tar:
            tar.add(library, "lib/libpdfium.so")
    pack("good")
    sums = [hashlib.sha256(f.read_bytes()).hexdigest() for f in (archive, library)]
    script = tmp_path / "prefetch.sh"
    script.write_text(re.sub(r"^chromium_\d+ linux-x64 .*$", f"chromium_1 linux-x64 {sums[0]} {sums[1]}",
                             SCRIPT.read_text(), flags=re.M))
    hook = tmp_path / "cache/hosted/pub.dev/pdfium_dart-1.0.0/hook/build.dart"
    hook.parent.mkdir(parents=True)
    hook.write_text("const _pdfiumRelease = 'chromium%2F1';\n")
    (tmp_path / "pubspec.lock").write_text('packages:\n  pdfium_dart:\n    version: "1.0.0"\n')
    curl = tmp_path / "bin/curl"
    curl.parent.mkdir()
    curl.write_text(f'#!/bin/bash\necho asked >>"{tmp_path}/asked"\ncp "{archive}" "${{@: -1}}"\n')
    curl.chmod(0o755)
    place = tmp_path / "out/chromium_1/linux-x64/libpdfium.so"

    def run(arch="x64"):
        done = subprocess.run(["bash", script, "linux", arch], cwd=tmp_path, capture_output=True, text=True, env={
            "PATH": f"{curl.parent}:/usr/bin:/bin", "PUB_CACHE": str(tmp_path / "cache"), "HOME": str(tmp_path),
            "PDFIUM_DEST_ROOT": str(tmp_path / "out")})
        return done.returncode, done.stderr
    return run, pack, place, tmp_path / "asked"


def test_the_library_is_downloaded_once(fetch):
    run, _, place, asked = fetch
    assert run() == (0, "") and place.read_text() == "good"
    assert run() == (0, "") and asked.read_text() == "asked\n"


def test_another_file_in_its_place_is_replaced(fetch):
    run, _, place, _ = fetch
    place.parent.mkdir(parents=True)
    place.write_text("half")
    code, said = run()
    assert code == 0 and "already here" in said and place.read_text() == "good"


def test_a_download_that_differs_is_not_used(fetch):
    run, pack, place, _ = fetch
    pack("other")
    code, said = run()
    assert code != 0 and "expected" in said and not place.exists()


def test_a_platform_without_a_sum_is_refused(fetch):
    run, _, place, _ = fetch
    code, said = run("arm64")
    assert code != 0 and "none is written" in said


def test_every_released_build_gets_it_first():
    """`flutter build` takes the file it finds, else it downloads one without a check."""
    workflows = "".join((ROOT / f).read_text() for f in (
        ".github/workflows/release.yml", ".github/workflows/linux.yml", ".github/actions/android-app/action.yml",
        "tool/mac_build.sh"))
    for target in ("android arm64", "win x64", "linux x64", "mac arm64", "mac x64"):
        assert f"prefetch_pdfium.sh {target}" in workflows, target
        assert re.search(rf"^chromium_\d+ {target.replace(' ', '-')} \w{{64}} \w{{64}}$", SCRIPT.read_text(), re.M), target
    for name in ("release", "linux"):
        text = (ROOT / f".github/workflows/{name}.yml").read_text()
        for build in re.finditer(r"flutter build (macos|windows|linux) --release", text):
            job = text[text.rfind("runs-on:", 0, build.start()):build.start()]
            assert "prefetch_pdfium.sh" in job or "stock_app" in job, build[0]
    mac = (ROOT / "tool/mac_build.sh").read_text()
    assert mac.index("prefetch_pdfium.sh mac x64") < mac.index("flutter build macos --release")
