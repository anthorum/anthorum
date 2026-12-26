import hashlib
import json

import transcribe_model as client
import transcribe_stages as stages

HEADER = '#import "/_system/tylog.typ" as tylog\n\n#show: tylog.note.with(\n  id: "audio-1",\n  title: "Audio 4_5798",\n  kind: "audio",\n%s)\n\n= Audio 4_5798\n\n== Transcript\n\n- 00:00 Olá.\n'
REPLY = json.dumps({
    "summary": "Resumo.", "scenes": [], "glossary": [], "references": [],
    "title": "Conversa sobre o ensaio", "tags": ["Teatro", "ensaio"],
    "action_items": [{"line": 1, "text": "Ligar ao André", "date": None, "kind": "task"}],
})


def _run(tmp_path, monkeypatch, header_extra="", reply=REPLY):
    note = tmp_path / "notes/a.typ"
    note.parent.mkdir(parents=True)
    note.write_text(HEADER % header_extra, encoding="utf-8")
    monkeypatch.setattr(client, "translate_connection", lambda settings: None)
    monkeypatch.setattr(client, "connection_credentials", lambda connection=None: (True, None, None))
    monkeypatch.setattr(client, "llm_chat", lambda settings, **kwargs: ("m", lambda messages: reply))
    lines = [{"start": 0.0, "kind": "speech", "text": "Olá."}]
    job = {"note": "notes/a.typ", "langs": ["pt"]}
    stages.context_stage(tmp_path, job, note, tmp_path / "_system/audio/a.json", lines, {},
                         lambda texts, source, target, langs: texts)
    proposal = tmp_path / "_system/enrich/audio" / (hashlib.sha1(b"notes/a.typ").hexdigest() + ".json")
    return note, json.loads(proposal.read_text(encoding="utf-8"))["items"]


def test_alias_and_tags_become_proposal_items(tmp_path, monkeypatch):
    note, items = _run(tmp_path, monkeypatch)
    by_kind = {item["kind"]: item for item in items}
    assert "alias" in by_kind
    assert by_kind["alias"]["text"] == "Conversa sobre o ensaio"
    assert by_kind["alias"]["id"].startswith("audio-alias:")
    assert by_kind["tags"]["text"] == "teatro, ensaio"
    assert by_kind["tags"]["id"].startswith("audio-tags:")
    assert by_kind["task"]["text"] == "Ligar ao André"
    assert "aliases:" not in note.read_text(encoding="utf-8")


def test_an_existing_alias_is_never_proposed_over(tmp_path, monkeypatch):
    _, items = _run(tmp_path, monkeypatch, header_extra='  aliases: ("Já tem",),\n')
    kinds = [item["kind"] for item in items]
    assert "alias" not in kinds
    assert "tags" in kinds


def test_no_title_and_no_tags_add_no_items(tmp_path, monkeypatch):
    reply = json.dumps({"summary": "R.", "scenes": [], "glossary": [], "references": [], "title": "", "tags": []})
    _, items = _run(tmp_path, monkeypatch, reply=reply)
    assert [item["kind"] for item in items] == []
