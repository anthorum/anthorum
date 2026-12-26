import json
import os

import enrich_worker as enrich

NOW = enrich.datetime(2026, 10, 24, 12, tzinfo=enrich.timezone.utc)


def _vault(tmp_path, tasks, text="+ https://github.com/VERT-sh/VERT\n"):
    vault = tmp_path / "vault"
    (vault / "daily/2026/10").mkdir(parents=True)
    (vault / "_system/settings").mkdir(parents=True)
    (vault / "_system/settings/ai.json").write_text(
        json.dumps({"schema": 1, "connections": [], "tasks": tasks}), encoding="utf-8")
    note = vault / "daily/2026/10/2026-10-22.typ"
    note.write_text(text, encoding="utf-8")
    os.utime(note, (0, 0))
    return vault


def test_off_with_bare_links_writes_the_marker_and_queues_nothing(tmp_path):
    vault = _vault(tmp_path, {})
    assert enrich.collect_links(vault, now=NOW) == 0
    marker = json.loads((vault / "_system/enrich/articles-off.json").read_text())
    assert marker == {"mode": "off", "links": 1}
    assert not (vault / "_system/jobs/articles").exists()


def test_explicit_off_counts_every_bare_link(tmp_path):
    vault = _vault(tmp_path, {"articles": {"mode": "off"}},
                   "+ https://github.com/VERT-sh/VERT\n+ https://www.reddit.com/r/x/y/\n")
    enrich.collect_links(vault, now=NOW)
    assert json.loads((vault / "_system/enrich/articles-off.json").read_text())["links"] == 2


def test_off_without_links_writes_nothing(tmp_path):
    vault = _vault(tmp_path, {}, "just text\n")
    enrich.collect_links(vault, now=NOW)
    assert not (vault / "_system/enrich/articles-off.json").exists()


def test_watch_mode_removes_a_stale_marker(tmp_path):
    vault = _vault(tmp_path, {"articles": {"mode": "watch"}})
    stale = vault / "_system/enrich/articles-off.json"
    stale.parent.mkdir(parents=True)
    stale.write_text('{"mode": "off", "links": 3}', encoding="utf-8")
    assert enrich.collect_links(vault, now=NOW) == 1
    assert not stale.exists()
