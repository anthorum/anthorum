import os
import subprocess
from pathlib import Path

QUIET = Path(__file__).with_name("quiet.sh")


def quiet(tmp_path, script):
    return subprocess.run(["bash", str(QUIET), "bash", "-c", script], capture_output=True, text=True,
                          env={**os.environ, "QUIET_DIR": str(tmp_path)})


def test_a_pass_prints_the_end_and_keeps_the_whole_output(tmp_path):
    run = quiet(tmp_path, "for i in $(seq 50); do echo line $i; done")
    assert run.returncode == 0
    assert run.stdout.splitlines()[:3] == ["line 48", "line 49", "line 50"]
    assert "passed" in run.stdout and "50 lines" in run.stdout
    assert len(next(tmp_path.iterdir()).read_text().splitlines()) == 50


def test_a_failure_prints_everything_but_the_passing_progress_lines(tmp_path):
    run = quiet(tmp_path, r"""cat <<'END'
00:00 +0: loading test/a_test.dart
00:00 +1: passes
printed by the failing test
00:01 +1 -1: fails [E]
  Expected: <2>
00:01 +2 -1: passes too
00:02 +2 -1: Some tests failed.
END
echo boom >&2; exit 3""")
    assert run.returncode == 3
    assert run.stdout.splitlines()[:-1] == [
        "printed by the failing test", "00:01 +1 -1: fails [E]", "  Expected: <2>",
        "boom", "00:02 +2 -1: Some tests failed."]
    assert "FAILED (exit 3)" in run.stdout
