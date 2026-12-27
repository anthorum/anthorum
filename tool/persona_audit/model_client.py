#!/usr/bin/env python3
"""The one client that asks a model about a picture of the app: a local OpenAI-compatible server (Unsloth
Studio, Ollama) or the owner's personal Claude. local_review.py imports it; the button walk
(packages/button_walk/lib/src/reviewer.dart) starts it:

  python3 tool/persona_audit/model_client.py < request.json

The request is {"url": "http://localhost:11434/v1" or "claude", "payload": a chat request}, the answer
{"text": "..."}, empty when the reply was cut off. Exit code 3: the account is at its limit, 1: it failed; the
reason is on stderr. No key is sent this way: the walk asks Ollama on this computer.
"""
import json
import os
import re
import socket
import subprocess
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import app_paths  # noqa: E402
import worker  # noqa: E402


def key(url):
    for env in ("ANTHORUM_LLM_KEY", "ANTHORUM_KEY_STUDIO"):
        if os.environ.get(env):
            return os.environ[env]
    home = Path.home()
    if (home / ".unsloth_key").is_file():
        return (home / ".unsloth_key").read_text().strip()
    keys = app_paths.keys_path()
    if keys.is_file():
        saved = json.loads(keys.read_text())
        return app_paths.server_key(saved, "studio", url.split("/v1/")[0] + "/v1") or ""
    return ""


def call(url, payload, timeout=900, secret=None):
    """One request to an OpenAI-compatible server; `secret` replaces the key this computer has for Studio."""
    data = json.dumps(payload).encode() if payload else None
    secret = app_paths.key_to_send(url, key(url) if secret is None else secret)
    req = urllib.request.Request(url, data=data, headers={
        "Content-Type": "application/json", **({"Authorization": f"Bearer {secret}"} if secret else {})})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read())


class AtLimit(Exception):
    """The account has no requests left for now."""


def claude_message(user):
    """The user part of a chat request as one stream-json line for `claude -p`."""
    content = []
    for block in [{"type": "text", "text": user}] if isinstance(user, str) else user:
        if block["type"] == "image_url":
            kind, data = re.match(r"data:([^;]+);base64,(.*)", block["image_url"]["url"], re.S).groups()
            block = {"type": "image", "source": {"type": "base64", "media_type": kind, "data": data}}
        content.append(block)
    return json.dumps({"type": "user", "message": {"role": "user", "content": content}}) + "\n"


def claude_answer(stdout, stderr=""):
    """The text of the result line; raises when Claude failed or is at its limit."""
    for line in stdout.splitlines():
        try:
            row = json.loads(line)
        except ValueError:
            continue
        if isinstance(row, dict) and row.get("type") == "result":
            text = str(row.get("result", ""))
            if not row.get("is_error"):
                return text
            raise (AtLimit if worker.LIMIT.search(text) else ValueError)(text[:300])
    text = (stdout + stderr).strip()[-300:]
    raise (AtLimit if worker.LIMIT.search(text) else ValueError)(text or "no answer")


def ask_claude(payload, timeout=600):
    """One screen to the owner's personal Claude: no tools, no project files, nothing saved."""
    system, user = (m["content"] for m in payload["messages"])
    env = {**worker.clean_env(), "CLAUDE_CONFIG_DIR": str(Path.home() / ".claude-personal")}
    with tempfile.TemporaryDirectory() as empty:
        run = subprocess.run(
            ["claude", "-p", "--model", payload["model"], "--system-prompt", system, "--tools", "",
             "--strict-mcp-config", "--setting-sources", "", "--disable-slash-commands", "--no-session-persistence",
             "--input-format", "stream-json", "--output-format", "stream-json", "--verbose"],
            input=claude_message(user), cwd=empty, env=env, capture_output=True, text=True, timeout=timeout)
    return claude_answer(run.stdout, run.stderr)


def answer(request):
    """The text for a request of the button walk; "" when the reply was cut off."""
    url, payload = request["url"].rstrip("/"), request["payload"]
    if url == "claude":
        return ask_claude(payload)
    server = urllib.parse.urlsplit(url)  # a computer that is off is told apart from a slow model
    socket.create_connection((server.hostname, server.port or (443 if server.scheme == "https" else 80)), 30).close()
    choice = call(f"{url}/chat/completions", payload, 600, secret="")["choices"][0]
    return "" if choice.get("finish_reason") == "length" else choice["message"].get("content") or ""


def main():
    try:
        text = answer(json.load(sys.stdin))
    except AtLimit as error:
        print(error, file=sys.stderr)
        sys.exit(3)
    except Exception as error:  # the walk shows the reason and goes on
        if isinstance(error, urllib.error.HTTPError):
            error = f"{error.code}: {error.read().decode(errors='replace')[:300]}"
        print(error, file=sys.stderr)
        sys.exit(1)
    json.dump({"text": text}, sys.stdout)  # plain ASCII, whatever the console speaks


if __name__ == "__main__":
    main()
