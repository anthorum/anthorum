"""The model client of the persona audit and the button walk, without calling a model.

    uv run --with pytest pytest tool/test_local_review.py -q
"""
import http.server
import json
import os
import shutil
import subprocess
import sys
import threading
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
CLIENT = ROOT / "packages/button_walk/tool/model_client.py"
sys.path.insert(0, str(ROOT / "tool/persona_audit"))
import model_client  # noqa: E402


def test_message_carries_text_and_picture():
    line = model_client.claude_message([
        {"type": "text", "text": "Screen"},
        {"type": "image_url", "image_url": {"url": "data:image/png;base64,QUJD"}}])
    content = json.loads(line)["message"]["content"]
    assert content[0] == {"type": "text", "text": "Screen"}
    assert content[1]["source"] == {"type": "base64", "media_type": "image/png", "data": "QUJD"}


def test_answer_is_the_result_line():
    out = '{"type":"system"}\n{"type":"result","is_error":false,"result":"[]"}\n'
    assert model_client.claude_answer(out) == "[]"


def test_a_limit_is_told_apart_from_a_failure():
    row = {"type": "result", "is_error": True, "result": "You've hit your session limit"}
    with pytest.raises(model_client.AtLimit):
        model_client.claude_answer(json.dumps(row))
    with pytest.raises(ValueError):
        model_client.claude_answer(json.dumps({**row, "result": "bad request"}))
    with pytest.raises(ValueError):
        model_client.claude_answer("")


def test_real_notes_never_go_to_claude(tmp_path):
    explore = tmp_path / "explore"
    explore.mkdir()
    (tmp_path / "PRIVATE").touch()
    (explore / "audit_set.txt").write_text("")
    run = subprocess.run([sys.executable, ROOT / "tool/persona_audit/local_review.py", explore, "accessibility"],
                         env={"ANTHORUM_LLM_URL": "claude", "PATH": "/usr/bin:/bin"}, capture_output=True, text=True)
    assert run.returncode != 0 and "local reviewers only" in run.stderr


class Server(http.server.BaseHTTPRequestHandler):
    seen, reply = [], {}

    def do_POST(self):
        Server.seen.append((self.path, self.headers.get("Authorization"),
                            json.loads(self.rfile.read(int(self.headers["Content-Length"])))))
        self.send_response(200 if Server.reply else 500)
        self.end_headers()
        self.wfile.write(json.dumps(Server.reply).encode())

    def log_message(self, *_):
        pass


def test_the_button_walk_asks_through_the_same_client():
    server = http.server.HTTPServer(("127.0.0.1", 0), Server)
    threading.Thread(target=server.serve_forever, daemon=True).start()

    def ask(finish="stop"):
        Server.reply = finish and {"choices": [{"finish_reason": finish, "message": {"content": "чай"}}]}
        request = {"url": f"http://127.0.0.1:{server.server_port}/v1", "payload": {"model": "m", "messages": []}}
        return subprocess.run([sys.executable, CLIENT], input=json.dumps(request),
                              env={**os.environ, "ANTHORUM_LLM_KEY": "secret"}, capture_output=True, text=True)
    try:
        assert json.loads(ask().stdout) == {"text": "чай"}
        assert Server.seen == [("/v1/chat/completions", None, {"model": "m", "messages": []})]
        assert json.loads(ask("length").stdout) == {"text": ""}  # a cut-off reply is no answer
        failed = ask(None)
        assert failed.returncode == 1 and "500" in failed.stderr
    finally:
        server.shutdown()
        server.server_close()


def test_at_the_limit_the_walk_can_go_on_later(tmp_path):
    claude = tmp_path / "claude"
    claude.write_text("#!/bin/sh\ncat > /dev/null\n"
                      "echo '{\"type\": \"result\", \"is_error\": true, \"result\": \"You hit your weekly limit\"}'\n")
    claude.chmod(0o755)
    messages = [{"role": "system", "content": "s"}, {"role": "user", "content": "u"}]
    done = subprocess.run([sys.executable, CLIENT],
                          input=json.dumps({"url": "claude", "payload": {"model": "sonnet", "messages": messages}}),
                          env={"PATH": f"{tmp_path}:/usr/bin:/bin", "HOME": str(tmp_path)}, capture_output=True, text=True)
    assert done.returncode == 3 and "weekly limit" in done.stderr


@pytest.mark.parametrize("personal", [False, True])
def test_the_client_of_the_package_works_alone(tmp_path, personal):
    alone = shutil.copy(CLIENT, tmp_path)
    if personal:
        (tmp_path / ".claude-personal").mkdir()
    claude = tmp_path / "claude"  # answers with the settings folder it was given
    claude.write_text(f"#!{sys.executable}\n"
                      "import json, os\n"
                      "print(json.dumps({'type': 'result', 'result': os.environ.get('CLAUDE_CONFIG_DIR', 'default')}))\n")
    claude.chmod(0o755)
    messages = [{"role": "system", "content": "s"}, {"role": "user", "content": "u"}]
    done = subprocess.run([sys.executable, "-I", alone], cwd=tmp_path,
                          input=json.dumps({"url": "claude", "payload": {"model": "sonnet", "messages": messages}}),
                          env={"PATH": f"{tmp_path}:/usr/bin:/bin", "HOME": str(tmp_path),
                               "CLAUDE_CONFIG_DIR": "of-the-caller"}, capture_output=True, text=True)
    assert done.returncode == 0, done.stderr
    assert json.loads(done.stdout) == {"text": str(tmp_path / ".claude-personal") if personal else "default"}
