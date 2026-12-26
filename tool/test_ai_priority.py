"""Connection priority (A, B, C): the first connection that answers wins."""
import json

import pytest

import enrich_worker as enrich
import transcribe_files as files
import transcribe_model as client

CONNECTIONS = [{"id": "studio", "kind": "openai-compatible", "url": "http://studio.invalid/v1"},
               {"id": "chatgpt", "kind": "codex-cli", "url": "cli:codex", "cloud": True},
               {"id": "claude", "kind": "claude-cli", "url": "cli:claude", "cloud": True}]
PRIORITY = ["studio", "chatgpt", "claude"]


def test_settings_keep_priority_and_reject_unknown(tmp_path):
    path = tmp_path / "_system/settings/ai.json"
    path.parent.mkdir(parents=True)
    path.write_text(json.dumps({"schema": 1, "connections": CONNECTIONS,
                                "tasks": {"translate": {"priority": PRIORITY}}}))
    settings = files.load_ai_settings(tmp_path)
    assert [entry["id"] for entry in client.task_connections(settings, settings["tasks"]["translate"])] == PRIORITY
    assert client.translate_connection(settings)["id"] == "studio"
    with pytest.raises(ValueError, match="Unknown translation connection: gone"):
        client.task_connections(settings, {"priority": ["gone"]})
    assert client.task_connections(settings, {}) == [None]


def test_translate_chat_falls_to_the_next_and_skips_a_dead_one(monkeypatch):
    calls = []

    def server(settings, connection, **options):
        calls.append("start " + connection["id"])
        raise ValueError("server is off")

    def cli(kind, messages, seconds=None):
        calls.append(kind)
        if kind == "codex-cli":
            raise ValueError("usage limit")
        return "from claude"

    monkeypatch.setattr(client, "_server_chat", server)
    monkeypatch.setattr(client, "cli_chat", cli)
    settings = {"connections": CONNECTIONS, "tasks": {"translate": {"priority": PRIORITY, "model": "m"}}}
    _, chat = client.llm_chat(settings)
    assert chat([{"role": "user", "content": "x"}]) == "from claude"
    assert chat([{"role": "user", "content": "y"}]) == "from claude"
    assert calls == ["start studio", "codex-cli", "claude-cli", "codex-cli", "claude-cli"]  # studio started once

    monkeypatch.setattr(client, "cli_chat", lambda *a, **k: (_ for _ in ()).throw(ValueError("down")))
    with pytest.raises(ValueError, match="studio: server is off; chatgpt: down; claude: down"):
        client.llm_chat(settings)[1]([{"role": "user", "content": "x"}])


def test_translate_fallback_server_uses_its_own_model(monkeypatch):
    models = []

    def server(settings, connection, **options):
        models.append((connection["id"], settings["tasks"]["translate"].get("model")))
        if connection["id"] == "studio":
            raise ValueError("server is off")
        return "gemma4:12b", lambda messages, json_mode=False: "from mac"

    monkeypatch.setattr(client, "_server_chat", server)
    mac = {"id": "mac", "kind": "openai-compatible", "url": "http://127.0.0.1:11434/v1", "model": "gemma4:12b"}
    settings = {"connections": [CONNECTIONS[0], mac],
                "tasks": {"translate": {"priority": ["studio", "mac"], "model": "big"}}}
    assert client.llm_chat(settings)[1]([{"role": "user", "content": "x"}]) == "from mac"
    assert models == [("studio", "big"), ("mac", "gemma4:12b")]


def test_enrich_chat_uses_priority(monkeypatch):
    monkeypatch.setattr(enrich.client, "probe_connection", lambda base, key: (_ for _ in ()).throw(OSError("off")))
    monkeypatch.setattr(enrich.client, "cli_chat", lambda kind, messages: {"claude-cli": "{}"}[kind])
    chat = enrich.make_chat({"priority": ["studio", "claude"], "model": "m"}, CONNECTIONS)
    assert chat([{"role": "user", "content": "x"}]) == ("{}", "claude-cli", "claude")


def test_cli_reply_is_read_from_the_out_file(monkeypatch):
    monkeypatch.setitem(client.CLI, "claude-cli", 'printf \'```json\\n{"a": 1}\\n```\' > "$OUT"; cat >/dev/null')
    assert client.cli_chat("claude-cli", [{"role": "user", "content": "x"}]) == '{"a": 1}'
    monkeypatch.setitem(client.CLI, "claude-cli", "cat >/dev/null; echo limit >&2; exit 1")
    with pytest.raises(ValueError, match="claude-cli: limit"):
        client.cli_chat("claude-cli", [{"role": "user", "content": "x"}])
