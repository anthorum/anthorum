import json

import enrich_store


def _legacy(vault, note, record):
    path = enrich_store.legacy_path(vault, note)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(record), encoding="utf-8")


def test_same_layout_as_the_app(tmp_path):
    assert enrich_store.bundle_path(tmp_path, "daily/2026/12/2026-12-20.typ") == \
        tmp_path / "_system/enrich/by-folder/daily/2026/12/mentions.json"
    assert enrich_store.bundle_path(tmp_path, "Inbox.typ") == \
        tmp_path / "_system/enrich/by-folder/mentions.json"


def test_write_read_move_and_bundle(tmp_path):
    vault = tmp_path
    _legacy(vault, "daily/2026/11/2026-11-01.typ", {"schema": 1, "n": "a"})
    _legacy(vault, "daily/2026/11/2026-11-02.typ", {"schema": 1, "n": "b"})
    _legacy(vault, "daily/2026/10/2026-10-01.typ", {"schema": 1, "n": "stale"})
    enrich_store.write(vault, "daily/2026/10/2026-10-01.typ", {"schema": 1, "n": "new"})
    assert not enrich_store.legacy_path(vault, "daily/2026/10/2026-10-01.typ").exists()
    assert enrich_store.read(vault, "daily/2026/11/2026-11-01.typ")["n"] == "a"
    assert enrich_store.bundle(vault) == 2
    assert enrich_store.bundle(vault) == 0
    assert not (vault / enrich_store.LEGACY).exists()
    assert [(note, record["n"]) for note, record in enrich_store.items(vault)] == [
        ("daily/2026/10/2026-10-01.typ", "new"),
        ("daily/2026/11/2026-11-01.typ", "a"),
        ("daily/2026/11/2026-11-02.typ", "b"),
    ]
    assert enrich_store.move(vault, "daily/2026/11/2026-11-02.typ", "notes/B.typ")
    assert enrich_store.read(vault, "daily/2026/11/2026-11-02.typ") == {}
    assert enrich_store.read(vault, "notes/B.typ")["n"] == "b"
