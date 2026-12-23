"""The Claude route of tool/persona_audit/local_review.py, without calling Claude.

    uv run --with pytest pytest tool/test_local_review.py -q
"""
import json
import subprocess
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tool/persona_audit"))
import local_review  # noqa: E402


def test_message_carries_text_and_picture():
    line = local_review.claude_message([
        {"type": "text", "text": "Screen"},
        {"type": "image_url", "image_url": {"url": "data:image/png;base64,QUJD"}}])
    content = json.loads(line)["message"]["content"]
    assert content[0] == {"type": "text", "text": "Screen"}
    assert content[1]["source"] == {"type": "base64", "media_type": "image/png", "data": "QUJD"}


def test_answer_is_the_result_line():
    out = '{"type":"system"}\n{"type":"result","is_error":false,"result":"[]"}\n'
    assert local_review.claude_answer(out) == "[]"


def test_a_limit_is_told_apart_from_a_failure():
    row = {"type": "result", "is_error": True, "result": "You've hit your session limit"}
    with pytest.raises(local_review.AtLimit):
        local_review.claude_answer(json.dumps(row))
    with pytest.raises(ValueError):
        local_review.claude_answer(json.dumps({**row, "result": "bad request"}))
    with pytest.raises(ValueError):
        local_review.claude_answer("")


def test_real_notes_never_go_to_claude(tmp_path):
    explore = tmp_path / "explore"
    explore.mkdir()
    (tmp_path / "PRIVATE").touch()
    (explore / "audit_set.txt").write_text("")
    run = subprocess.run([sys.executable, ROOT / "tool/persona_audit/local_review.py", explore, "accessibility"],
                         env={"ANTHORUM_LLM_URL": "claude", "PATH": "/usr/bin:/bin"}, capture_output=True, text=True)
    assert run.returncode != 0 and "local reviewers only" in run.stderr
