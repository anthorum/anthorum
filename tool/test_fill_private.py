import io
import json
import os

import fill_worker as fill

PAGE = """#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "20261108-111220",
  title: "Ana Silva",
  kind: "person",
  aliases: (),
  properties: ({props}),
)

= Ana Silva
"""


class _Response(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *args):
        return False


def _vault(tmp_path, props):
    (tmp_path / "notes").mkdir()
    (tmp_path / "notes/c.typ").write_text(PAGE.replace("{props}", props), encoding="utf-8")
    requests = tmp_path / "_system/enrich/fill/requests"
    requests.mkdir(parents=True)
    (requests / "20261108-111220.json").write_text(json.dumps({"note": "notes/c.typ"}))
    return tmp_path


def test_private_person_makes_no_request(tmp_path):
    vault = _vault(tmp_path, ":")
    calls = []

    def opener(request, timeout=0):
        calls.append(request.full_url)
        return _Response(json.dumps(["", [], [], []]).encode())

    assert fill.process(vault, lambda m: ("{}", "m", "c"), opener) == 1
    assert calls == [], "a private person must not be searched on the web"
    draft = json.loads((vault / "_system/enrich/fill/20261108-111220.json").read_text())
    assert draft["sources"] == []
    assert not list((vault / "_system/enrich/fill/requests").iterdir())


def test_public_person_is_looked_up(tmp_path):
    vault = _vault(tmp_path, '"public": true,')
    calls = []

    def opener(request, timeout=0):
        calls.append(request.full_url)
        return _Response(json.dumps(["", [], [], []]).encode())

    fill.process(vault, lambda m: ("{}", "m", "c"), opener)
    assert calls, "public: true allows the lookup"
    draft = json.loads((vault / "_system/enrich/fill/20261108-111220.json").read_text())
    assert draft["status"] == "not_found"


def test_public_flag_is_read_from_the_header():
    page = PAGE.replace("{props}", '"public": true,')
    path_text = page
    assert fill.is_public(path_text) is True
    assert fill.is_public(PAGE.replace("{props}", ":")) is False


LINKER = """#import "/_system/tylog.typ" as tylog
#show: tylog.note.with(id: "d1", title: "Day")
- Met #tylog.ref-note("20261108-111220")[Ana Silva] at the lab, she runs the robotics group.
"""


def _web_never(request, timeout=0):
    raise AssertionError(f"web request for a private entity: {request.full_url}")


def test_private_company_makes_no_request(tmp_path):
    vault = _vault(tmp_path, ":")
    page = vault / "notes/c.typ"
    page.write_text(page.read_text().replace('kind: "person"', 'kind: "company"'), encoding="utf-8")
    fill.process(vault, lambda m: ("{}", "m", "c"), _web_never)
    draft = json.loads((vault / "_system/enrich/fill/20261108-111220.json").read_text())
    assert draft["sources"] == []
    assert draft["status"] == "skipped_private"


def test_private_entity_fills_from_vault_mentions(tmp_path):
    vault = _vault(tmp_path, ":")
    (vault / "daily").mkdir()
    (vault / "daily/2026-12-01.typ").write_text(LINKER, encoding="utf-8")
    seen = []

    def chat(messages):
        seen.append(messages)
        return ('{"properties": {}, "sections": {}}', "m", "c")

    fill.process(vault, chat, _web_never)
    draft = json.loads((vault / "_system/enrich/fill/20261108-111220.json").read_text())
    assert draft["sources"] == ["vault:daily/2026-12-01.typ"]
    assert "robotics group" in json.dumps(seen[0], ensure_ascii=False)
    assert "status" not in draft


def test_only_the_field_itself_makes_a_page_public():
    head = '#show: tylog.note.with(title: "{}", properties: ({}))\n\n{}\n'
    assert fill.is_public(head.format("A", "public: true", "x"))
    assert fill.is_public(head.format("A", '"public": "true"', "x"))
    for private in (head.format("public: true", ":", "x"), head.format("A", 'note: "public: true"', "x"),
                    head.format("A", ":", "public: true"), head.format("A", '"not-public": true', "x"),
                    head.format("A", '"public": false', "x"), "public: true\n"):
        assert not fill.is_public(private), private


def test_a_request_waits_for_a_note_that_sync_has_not_brought(tmp_path, monkeypatch):
    vault = _vault(tmp_path, ":")
    note = vault / "notes/c.typ"
    request = next((vault / "_system/enrich/fill/requests").glob("*.json"))
    text = note.read_text(encoding="utf-8")
    note.unlink()
    fill.process(vault, lambda messages: ("{}", "m", "c"))
    assert request.exists()
    old = fill.time.time() - fill.WAIT_SECONDS - 60
    os.utime(request, (old, old))
    fill.process(vault, lambda messages: ("{}", "m", "c"))
    assert not request.exists() and text


def test_a_draft_is_in_the_language_of_its_page():
    assert fill.language_of({"title": "Вера", "text": ""}) == "Russian"
    assert fill.language_of({"title": "Ana Silva", "text": "Olá"}) != "Russian"
