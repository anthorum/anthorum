"""The release check for old Linux versions: what it accepts, and that it never passes without looking."""
import shutil
import subprocess
from pathlib import Path

import pytest

SCRIPT = Path(__file__).with_name("assert_glibc.sh")
pytestmark = pytest.mark.skipif(not (shutil.which("objdump") and Path("/usr/bin/ls").exists()), reason="needs Linux tools")


def check(path, most):
    return subprocess.run(["bash", str(SCRIPT), str(path), most], capture_output=True, text=True).returncode == 0


def test_a_file_and_a_folder_are_checked(tmp_path):
    shutil.copy("/usr/bin/ls", tmp_path / "ls")
    assert check(tmp_path / "ls", "9.99") and check(tmp_path, "9.99")
    assert not check(tmp_path / "ls", "2.0") and not check(tmp_path, "2.0")


def test_nothing_to_look_at_is_no_pass(tmp_path):
    assert not check(tmp_path / "missing", "9.99")
    (tmp_path / "a.txt").write_text("text")
    assert not check(tmp_path, "9.99")
