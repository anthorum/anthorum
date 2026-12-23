"""The reset that runs on the phone, tried with this machine's shell."""
import os
import subprocess
import sys
import time
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent / "persona_audit"))
import phone_vault  # noqa: E402


def files(root):
    return {str(f.relative_to(root)): f.read_text() for f in root.rglob("*") if f.is_file()}


def test_only_what_changed_is_put_back(tmp_path):
    seed, vault, script = tmp_path / "seed", tmp_path / "vault", tmp_path / "reset.sh"
    for name in (".made-up", "notes/a b.typ", "notes/deep/c.typ", "notes/same.typ"):
        (seed / name).parent.mkdir(parents=True, exist_ok=True)
        (seed / name).write_text(name)
    vault.mkdir()
    (vault / "old.typ").write_text("from an earlier vault")
    script.write_text(phone_vault.SCRIPT)

    def reset():
        return subprocess.run(["sh", script, vault, seed], check=True, capture_output=True, text=True).stdout

    assert "full copy" in reset()
    assert files(vault) == files(seed)
    untouched = os.stat(vault / "notes/same.typ").st_mtime_ns
    time.sleep(0.05)
    (vault / "notes/a b.typ").write_text("typed by the explorer")
    (vault / "notes/new.typ").write_text("new")
    (vault / "notes/deep/c.typ").unlink()
    (vault / "notes/deep").rmdir()
    assert "restored 2 changed, 1 missing" in " ".join(reset().split())
    assert files(vault) == files(seed)
    assert os.stat(vault / "notes/same.typ").st_mtime_ns == untouched
    assert "restored 0 changed, 0 missing" in " ".join(reset().split())


def test_another_folder_is_never_emptied():
    with pytest.raises(SystemExit):
        phone_vault.reset(["adb"], "/sdcard/Documents/Vault", "/sdcard/seed")
