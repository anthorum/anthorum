import json
import os
import subprocess
import sys
from pathlib import Path

TOOL = Path(__file__).with_name("thread_size.py")


def log(tmp_path, *sizes):
    file = tmp_path / "projects/p/s1.jsonl"
    file.parent.mkdir(parents=True, exist_ok=True)
    rows = [{"type": "assistant", "message": {"usage": {"input_tokens": 1, "cache_read_input_tokens": n}}} for n in sizes]
    side = {"type": "assistant", "isSidechain": True, "message": {"usage": {"input_tokens": 9}}}
    file.write_text("\n".join(map(json.dumps, [*rows, side, {"type": "user"}])))
    return file


def run(tmp_path, *words, given=""):
    env = {**os.environ, "CLAUDE_CONFIG_DIR": str(tmp_path), "CLAUDE_CODE_SESSION_ID": "s1", "TMPDIR": str(tmp_path)}
    return subprocess.run([sys.executable, TOOL, *words], input=given, env=env, capture_output=True, text=True,
                          check=True).stdout


def test_silent_below_the_limit_and_without_a_log(tmp_path):
    assert run(tmp_path) == ""
    log(tmp_path, 200_000, 149_000)
    assert run(tmp_path) == ""


def test_said_once_per_step(tmp_path):
    log(tmp_path, 160_000)
    assert "160,001 tokens" in run(tmp_path)
    assert run(tmp_path) == ""
    log(tmp_path, 210_000)
    assert "210,001 tokens" in run(tmp_path)


def test_as_a_hook_it_answers_in_json(tmp_path):
    given = json.dumps({"hook_event_name": "PostToolUse", "transcript_path": str(log(tmp_path, 160_000))})
    out = json.loads(run(tmp_path, "--hook", given=given))["hookSpecificOutput"]
    assert out["hookEventName"] == "PostToolUse" and "160,001" in out["additionalContext"]
