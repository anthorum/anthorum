#!/usr/bin/env python3
"""The model client of packages/button_walk/tool/model_client.py with this repository's keys, for
local_review.py. The requests and their rules are there.
"""
import importlib.util
import json
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import app_paths  # noqa: E402

_spec = importlib.util.spec_from_file_location(
    "button_walk_model_client", Path(__file__).resolve().parents[2] / "packages/button_walk/tool/model_client.py")
_client = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_client)
AtLimit, claude_message, claude_answer = _client.AtLimit, _client.claude_message, _client.claude_answer
ask_claude, answer, main = _client.ask_claude, _client.answer, _client.main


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
    return _client.call(url, payload, timeout, app_paths.key_to_send(url, key(url) if secret is None else secret))


if __name__ == "__main__":
    main()
