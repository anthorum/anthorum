import json
import os
import time
from pathlib import Path

import pytest

import enrich_store
import enrich_worker as enrich


DAY = """#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "2026-10-22",
  title: "2026-10-22",
  kind: "daily",
  date: "2026-10-22",
  tags: ("journal",),
)

= 2026-10-22

\\- 09:14 в метро. Катя приехала.

== Reading
- Read: Lisbon news

- 09:36 call with André about IADE.
"""


@pytest.fixture(autouse=True)
def isolated(tmp_path, monkeypatch):
    monkeypatch.setattr(enrich.client.Path, "home", lambda: tmp_path)
    monkeypatch.delenv("ANTHORUM_LLM_MODEL", raising=False)
    # Fixture days are fixed dates; keep them inside the window whatever today is.
    monkeypatch.setitem(enrich.run_once.__kwdefaults__, "since_days", 36500)


def vault_with(tmp_path, mode="watch"):
    vault = tmp_path / "vault"
    (vault / "daily/2026/10").mkdir(parents=True)
    (vault / "_system/settings").mkdir(parents=True)
    (vault / "_system/settings/ai.json").write_text(json.dumps(
        {"schema": 1, "connections": [], "tasks": {"enrich": {"mode": mode, "time": "03:00"}}}))
    note = vault / "daily/2026/10/2026-10-22.typ"
    note.write_text(DAY, encoding="utf-8")
    os.utime(note, (0, 0))
    return vault, note


def test_body_lines_keep_text_after_legacy_marker():
    text = DAY + "\n" + enrich.AUTO_MARKER + "\n== Mentions\n- x\n"
    assert [line for _, line in enrich.body_lines(text)] == [
        "\\- 09:14 в метро. Катя приехала.", "- 09:36 call with André about IADE.", "- x"]
    assert enrich.content_sha(text) != enrich.content_sha(DAY)


def test_parse_reply_drops_hallucinated_surfaces():
    lines = enrich.body_lines(DAY)
    reply = json.dumps({"mentions": [
        {"surface": "Катя", "type": "person", "line": 13, "hints": ["Екатерина", "Katia"]},
        {"surface": "andre", "type": "person", "line": 18},
        {"surface": "Barbara", "type": "person", "line": 13},
        {"surface": "IADE", "type": "university", "line": 18, "entity": "iade"},
    ], "keywords": ["метро", ""]})
    mentions, keywords, _, loans = enrich.parse_reply("```json\n" + reply + "\n```", lines)
    assert loans == []
    assert [(m["surface"], m["type"]) for m in mentions] == [
        ("Катя", "person"), ("andre", "person"), ("IADE", "topic")]
    assert mentions[2]["entity"] == "iade"
    assert keywords == ["метро"]


def test_parse_reply_requires_whole_surface():
    reply = json.dumps({"mentions": [
        {"surface": "Андрей", "type": "person", "line": 1},
        {"surface": "ANGELA", "type": "person", "line": 2},
    ]})
    mentions, _, _, _ = enrich.parse_reply(reply, [(1, "Андрейб"), (2, "Angela!")])
    assert [m["surface"] for m in mentions] == ["ANGELA"]


def test_parse_reply_drops_page_code():
    line = '#anthorum.ref-note("a")[A] #Blender tylog.typ anthorum.org'
    names = ["#anthorum.ref-note", "#Blender", "tylog.typ", "anthorum.org"]
    reply = json.dumps({"mentions": [{"surface": n, "type": "project", "line": 1} for n in names]})
    mentions, _, _, _ = enrich.parse_reply(reply, [(1, line)])
    assert [m["surface"] for m in mentions] == ["#Blender", "anthorum.org"]


def test_run_once_writes_mentions_and_is_idempotent(tmp_path):
    vault, note = vault_with(tmp_path)
    calls = []

    def chat(messages):
        calls.append(messages)
        return json.dumps({"mentions": [{"surface": "Катя", "type": "person", "line": 13}],
                           "keywords": []}), "m", "c"

    assert enrich.run_once(vault, chat=chat, state_path=tmp_path / "s.json") == 1
    out = enrich_store.read(vault, "daily/2026/10/2026-10-22.typ")
    assert out["note"] == "daily/2026/10/2026-10-22.typ"
    assert out["mentions"][0]["surface"] == "Катя"
    # Legacy marker edits must trigger a re-extraction.
    note.write_text(DAY + enrich.AUTO_MARKER + "\n", encoding="utf-8")
    os.utime(note, (0, 0))
    assert enrich.run_once(vault, chat=chat, state_path=tmp_path / "s.json") == 1
    assert len(calls) == 2


def test_run_once_respects_off_and_settling(tmp_path):
    vault, note = vault_with(tmp_path, mode="off")
    chat = lambda messages: pytest.fail("must not call the model")
    assert enrich.run_once(vault, chat=chat, state_path=tmp_path / "s.json") == 0
    vault2, note2 = vault_with(tmp_path / "b")
    os.utime(note2)  # just edited
    assert enrich.run_once(vault2, chat=chat, state_path=tmp_path / "s2.json") == 0


def test_failed_note_waits_for_a_change_or_tomorrow(tmp_path):
    vault, note = vault_with(tmp_path)
    calls = []

    def chat(messages):
        calls.append(1)
        raise ValueError("down")

    enrich.run_once(vault, chat=chat, state_path=tmp_path / "s.json")
    enrich.run_once(vault, chat=chat, state_path=tmp_path / "s.json")
    assert len(calls) == 1
    note.write_text(DAY + "- more\n", encoding="utf-8")
    os.utime(note, (0, 0))
    enrich.run_once(vault, chat=chat, state_path=tmp_path / "s.json")
    assert len(calls) == 2
    tomorrow = enrich.datetime.now(enrich.timezone.utc) + enrich.timedelta(days=1)
    enrich.run_once(vault, chat=chat, state_path=tmp_path / "s.json", now=tomorrow)
    assert len(calls) == 3


def test_old_days_wait_for_process_now(tmp_path):
    vault, note = vault_with(tmp_path)
    calls = []

    def chat(messages):
        calls.append(1)
        return json.dumps({"mentions": [], "keywords": []}), "m", "c"

    later = enrich.datetime(2027, 6, 1, tzinfo=enrich.timezone.utc)
    assert enrich.run_once(vault, chat=chat, now=later, state_path=tmp_path / "s.json",
                           since_days=90) == 0
    (vault / "_system/enrich").mkdir(parents=True, exist_ok=True)
    (vault / "_system/enrich/run-request.json").write_text(json.dumps({"requested_at": "x"}))
    assert enrich.run_once(vault, chat=chat, now=later, state_path=tmp_path / "s.json",
                           since_days=90) == 1
    assert len(calls) == 1


def test_content_sha_ignores_trailing_blanks_like_the_app():
    body = "= Day\n\nв точку . \n\n\n"
    with_block = "= Day\n\nв точку .\n\n" + enrich.AUTO_MARKER + "\n"
    assert enrich.content_sha(body) != enrich.content_sha(with_block)
    assert enrich.content_sha(with_block) != enrich.content_sha(with_block + "new text\n")
    # Pinned in packages/anthorum_core/test/enrich/enrich_test.dart too.
    assert enrich.content_sha(body) == "98e4ab71821ed482817f51df3f49becd38aea18e74b37327571cc5b29397e91a"


def test_second_worker_exits_while_one_runs(tmp_path, monkeypatch):
    import fcntl
    calls = []
    monkeypatch.setattr(enrich, "run_once", lambda *a, **k: calls.append(1))
    import app_paths
    lock = app_paths.workers_dir() / "enrich.lock"
    lock.parent.mkdir(parents=True, exist_ok=True)
    with open(lock, "w") as held:
        fcntl.flock(held, fcntl.LOCK_EX | fcntl.LOCK_NB)
        enrich.main(["--vault", str(tmp_path), "--once"])
    assert calls == []
    enrich.main(["--vault", str(tmp_path), "--once"])
    assert calls == [1]


def test_notes_only_with_include_notes(tmp_path):
    vault, _ = vault_with(tmp_path)
    page = vault / "notes/Logseq page.typ"
    page.parent.mkdir(parents=True)
    page.write_text("= Page\n\nmet André\n", encoding="utf-8")
    os.utime(page, (0, 0))
    chat = lambda messages: (json.dumps({"mentions": [], "keywords": []}), "m", "c")
    assert enrich.run_once(vault, chat=chat, state_path=tmp_path / "s.json") == 1
    assert enrich.run_once(vault, chat=chat, state_path=tmp_path / "s.json", include_notes=True) == 1
    assert enrich_store.read(vault, "notes/Logseq page.typ")


def test_long_pages_are_cut_to_fit_the_context():
    lines = [(i, "x" * 1000) for i in range(1, 100)]
    content = enrich.build_messages(lines, [])[1]["content"]
    assert len(content) < enrich.MAX_CHARS + 1000


def test_markers_learn_from_tagged_lines_and_are_validated(tmp_path):
    vault, note = vault_with(tmp_path)
    (vault / "_index").mkdir()
    (vault / "_index/index.json").write_text(json.dumps({"notes": [
        {"id": "fx", "title": "fixit", "kind": "note", "aliases": []}]}))
    old = vault / "daily/2026/10/2026-10-07.typ"
    old.write_text('\\- 21:50 #tylog.ref-note("fx")[fixit] search jumps to today\n'
                   '#tylog.ref-note("fixit")[fixit] paste loses the image\n', encoding="utf-8")
    markers = enrich.load_markers(vault, {"markers": ["fixit"]}, enrich.read_index(vault))
    assert markers[0]["examples"] == ["search jumps to today", "paste loses the image"]
    assert enrich.load_markers(vault, {}, enrich.read_index(vault)) == []
    lines = enrich.body_lines(DAY)
    reply = json.dumps({"mentions": [], "keywords": [], "markers": [
        {"line": 18, "marker": "fx"}, {"line": 18, "marker": "fx"},
        {"line": 99, "marker": "fx"}, {"line": 13, "marker": "other"},
        {"line": 13, "marker": "fixit"}]})  # Ornith often answers with the title
    assert enrich.parse_reply(reply, lines, markers)[2] == [
        {"line": 18, "marker": "fx"}, {"line": 13, "marker": "fx"}]
    system = enrich.build_messages(lines, [], markers)[0]["content"]
    assert "MARKERS" in system


def test_a_forgotten_no_is_no_example(tmp_path):
    vault, note = vault_with(tmp_path)
    (vault / "_index").mkdir()
    (vault / "_index/index.json").write_text(json.dumps({"notes": [
        {"id": "fx", "title": "fixit", "kind": "note", "aliases": []}]}))
    ledger = vault / "_system/enrich/feedback"
    ledger.mkdir(parents=True)

    def rejected(*decisions):
        (ledger / "dev.jsonl").write_text("".join(json.dumps(
            {"decision": d, "surface": "a line", "entity": "marker:fx", "at": f"2026-10-0{i + 1}"}) + "\n"
            for i, d in enumerate(decisions)), encoding="utf-8")
        return enrich.load_markers(vault, {"markers": ["fixit"]}, enrich.read_index(vault))[0]["not"]

    assert rejected("reject") == ["a line"]
    assert rejected("reject", "forgotten") == []
    assert rejected("reject", "forgotten", "recalled") == ["a line"]
    assert rejected("reject", "reject", "forgotten") == []  # said twice, forgotten once
    assert rejected("reject", "reject", "forgotten", "recalled") == ["a line"] * 2


def test_a_run_reads_the_daily_pages_for_markers_only_when_it_asks(tmp_path, monkeypatch):
    vault, note = vault_with(tmp_path)
    reads = []
    monkeypatch.setattr(enrich, "load_markers", lambda *a: reads.append(1) or [])

    def chat(messages):
        return json.dumps({"mentions": [], "keywords": []}), "m", "c"

    for _ in range(3):
        enrich.run_once(vault, chat=chat, state_path=tmp_path / "s.json")
    assert reads == [1]


def test_a_page_that_did_not_change_is_not_read_again(tmp_path, monkeypatch):
    vault, _ = vault_with(tmp_path)
    old = time.time() - 9999
    pages = [vault / "notes/Audio 1.typ", vault / "notes/Audio plans.typ"]
    for page, kind in zip(pages, ("audio", "note")):
        page.parent.mkdir(exist_ok=True)
        page.write_text(f'#show: tylog.note.with(id: "{kind}", kind: "{kind}")\n\nMet Bob\n')
        os.utime(page, (old, old))
    asked, reads, real = [], [], enrich.vault_files.read_text

    def chat(messages):
        asked.append(messages)
        return '{"mentions": []}', "m", "c"

    def run():
        reads.clear()
        enrich.run_once(vault, chat=chat, state_path=tmp_path / "s.json")
        return [Path(path).name for path in reads if Path(path) in pages]

    monkeypatch.setattr(enrich.vault_files, "read_text", lambda path: reads.append(path) or real(path))
    run()
    first = len(asked)
    assert run() == []
    assert len(asked) == first
    pages[0].write_text(pages[0].read_text() + "Met Ann\n")
    os.utime(pages[0], (old + 5, old + 5))
    assert set(run()) == {"Audio 1.typ"}
    assert len(asked) == first + 1


def test_an_unreadable_page_does_not_stop_the_run(tmp_path):
    vault, note = vault_with(tmp_path)
    bad = note.with_name("2026-10-23.typ")
    bad.write_bytes(b"\xff\xfe broken")
    os.utime(bad, (1, 1))
    asked = []

    def chat(messages):
        asked.append(1)
        return json.dumps({"mentions": [], "keywords": []}), "m", "c"

    enrich.run_once(vault, chat=chat, state_path=tmp_path / "s.json")
    assert asked == [1]
    assert bad.read_bytes() == b"\xff\xfe broken"


def test_old_prompt_version_is_read_again(tmp_path):
    vault, note = vault_with(tmp_path)
    calls = []

    def chat(messages):
        calls.append(1)
        return json.dumps({"mentions": [], "keywords": []}), "m", "c"

    enrich.run_once(vault, chat=chat, state_path=tmp_path / "s.json")
    data = enrich_store.read(vault, "daily/2026/10/2026-10-22.typ")
    assert data["prompt"] == enrich.PROMPT_VERSION and data["markers"] == []
    data["prompt"] = 1
    enrich_store.write(vault, "daily/2026/10/2026-10-22.typ", data)
    enrich.run_once(vault, chat=chat, state_path=tmp_path / "s.json")
    assert len(calls) == 2


def test_build_messages_describes_equipment_and_loans():
    system = enrich.build_messages([(1, "borrowed a kit")], [])[0]["content"]
    assert '"type": "person|place|organization|software|project|event|topic|equipment"' in system
    assert '"loans": [{"line": int' in system
    assert '"VR glasses no. 3"' in system and '"VR-очки №3"' in system


@pytest.mark.parametrize("line_text,mentions,loan", [
    ("- 14:05 Student 2031 booked an appointment in the lab, asked for Equipment A and B, has problems with the ESP32 library",
     [{"surface": "Equipment A", "type": "equipment", "line": 1},
      {"surface": "Equipment B", "type": "equipment", "line": 1},
      {"surface": "ESP32 library", "type": "topic", "line": 1}],
     {"line": 1, "borrower": "Student 2031", "purpose": "consultation", "topic": "ESP32 library"}),
    ("- 11:20 Для занятия у Жозе Траса студент взял VR-очки №3",
     [{"surface": "VR-очки №3", "type": "equipment", "line": 1,
       "hints": ["VR-очки 3", "VR glasses 3"]}],
     {"line": 1, "borrower": "студент", "purpose": "class"}),
    ("- 11:20 for José Traça class a student took VR glasses no. 3",
     [{"surface": "VR glasses no. 3", "type": "equipment", "line": 1}],
     {"line": 1, "borrower": "student", "purpose": "class"}),
])
def test_equipment_mentions_and_loans_are_validated(line_text, mentions, loan):
    lines = [(1, line_text)]
    reply = json.dumps({"mentions": mentions, "loans": [loan]})
    parsed_mentions, _, _, loans = enrich.parse_reply(reply, lines)
    accepted = [m for m in mentions if m["surface"].casefold() in line_text.casefold()]
    assert parsed_mentions == [{"surface": m["surface"], "type": m["type"],
                                "line": 1, "hints": m.get("hints", [])} for m in accepted]
    assert loans == [loan]


def test_invalid_and_duplicate_loans_are_dropped():
    lines = [(1, "student borrowed Equipment A"), (2, "student called about class")]
    mentions = [{"surface": "Equipment A", "type": "equipment", "line": 1}]
    reply = json.dumps({"mentions": mentions, "loans": [
        {"line": 2, "purpose": "class"},  # no equipment mention
        {"line": 1, "borrower": "invented", "purpose": "bogus", "topic": "  "},
        {"line": 1, "borrower": "student", "purpose": "lab", "topic": "Second"},
        "bad item"]})
    assert enrich.parse_reply(reply, lines)[3] == [{"line": 1}]


def test_equipment_surface_must_exist_on_line():
    reply = json.dumps({"mentions": [{"surface": "Equipment B", "type": "equipment", "line": 1}],
                        "loans": [{"line": 1, "purpose": "lab"}]})
    mentions, _, _, loans = enrich.parse_reply(reply, [(1, "asked for Equipment A")])
    assert mentions == [] and loans == []


def test_known_entities_are_complete_and_exclude_equipment():
    notes = ([{"id": f"p{i}", "title": f"P{i}", "kind": "person", "aliases": []} for i in range(205)]
             + [{"id": f"e{i}", "title": f"E{i}", "kind": "equipment", "aliases": ["alias"]} for i in range(160)])
    entities = enrich.known_entities({"notes": notes})
    assert len(entities) == 205
    assert entities[-1]["id"] == "p204"
    assert all(item["kind"] != "equipment" for item in entities)


def test_domain_classes_are_offered_as_their_core_kind(tmp_path):
    folder = tmp_path / "_system/settings/ontology"
    folder.mkdir(parents=True)
    (folder / "techlab.json").write_text(json.dumps({"schema": 1, "classes": {
        "lab": {"is_a": "place"}, "fablab": {"is_a": "lab"}, "loop": {"is_a": "loop"}}}))
    (folder / "bad.json").write_text("{")
    bases = enrich.base_kinds(tmp_path)
    assert bases == {"lab": "place", "fablab": "place"}
    notes = [{"id": "f", "title": "FabLab", "kind": "fablab"}, {"id": "x", "title": "X", "kind": "loop"}]
    assert enrich.known_entities({"notes": notes}) == []
    assert enrich.known_entities({"notes": notes}, bases) == [
        {"id": "f", "title": "FabLab", "kind": "place", "aliases": []}]


def test_run_once_writes_loans_and_preserves_content_sha(tmp_path):
    vault, note = vault_with(tmp_path)
    day = "= 2026-10-22\n\n- 14:05 Student 2031 booked an appointment in the lab, asked for Equipment A and B, has problems with the ESP32 library\n"
    note.write_text(day, encoding="utf-8")
    os.utime(note, (0, 0))
    expected_sha = enrich.content_sha(day)
    def chat(messages):
        line = enrich.body_lines(day)[0][0]
        return json.dumps({"mentions": [{"surface": "Equipment A", "type": "equipment", "line": line}],
                           "loans": [{"line": line, "borrower": "Student 2031", "purpose": "consultation",
                                      "topic": "ESP32 library"}]}), "m", "c"
    assert enrich.run_once(vault, chat=chat, state_path=tmp_path / "s.json") == 1
    out = enrich_store.read(vault, "daily/2026/10/2026-10-22.typ")
    assert out["prompt"] == enrich.PROMPT_VERSION and out["content_sha"] == expected_sha
    assert out["loans"] == [{"line": 3, "borrower": "Student 2031", "purpose": "consultation",
                             "topic": "ESP32 library"}]


def test_markers_are_discovered_from_line_starts(tmp_path):
    vault, _ = vault_with(tmp_path)
    (vault / "_index").mkdir()
    (vault / "_index/index.json").write_text(json.dumps({"notes": [
        {"id": "fx", "title": "fixit", "kind": "note", "aliases": []}]}))
    recent = enrich.datetime.now().date() - enrich.timedelta(days=30)  # inside the window
    day = vault / f"daily/{recent:%Y/%m}/{recent.isoformat()}.typ"
    day.parent.mkdir(parents=True, exist_ok=True)
    day.write_text("\n".join(
        [f'\\- 0{i}:00 #tylog.ref-note("Чай")[Чай] сенча {i}' for i in range(5)]
        + ['#tylog.ref-note("fx")[fixit] crash', 'text with #tylog.ref-note("fx")[fixit] inline']),
        encoding="utf-8")
    markers = enrich.load_markers(vault, {}, enrich.read_index(vault))
    # "Чай" has no page, only links: still a marker. fixit: 1 filed line, below the bar.
    assert [(m["id"], m["title"]) for m in markers] == [("Чай", "Чай")]
    assert markers[0]["examples"][0] == "сенча 0"
    explicit = enrich.load_markers(vault, {"markers": ["fixit"]}, enrich.read_index(vault))
    assert explicit[0]["examples"] == ["crash"]  # inline mentions are not filings


def test_collect_links_queues_bare_links_of_recent_days(tmp_path):
    vault, note = vault_with(tmp_path)
    settings = json.loads((vault / "_system/settings/ai.json").read_text())
    settings["tasks"]["articles"] = {"mode": "watch"}
    (vault / "_system/settings/ai.json").write_text(json.dumps(settings))
    now = enrich.datetime(2026, 10, 24, 12, tzinfo=enrich.timezone.utc)
    note.write_text(
        "+ https://www.reddit.com/r/x/google\\_releases/\n"
        "+ see https://github.com/VERT-sh/VERT.\n"
        "+ https://www.google.com/search?q=x\n"
        "+ https://login.microsoftonline.com/common\n"
        '+ #link("https://kept.example/")[k]\n', encoding="utf-8")
    os.utime(note, (0, 0))
    assert enrich.collect_links(vault, now=now) == 2
    jobs = [json.loads(p.read_text()) for p in (vault / "_system/jobs/articles").glob("*.json")]
    assert [j["url"] for j in sorted(jobs, key=lambda j: j["url"])] == [
        "https://github.com/VERT-sh/VERT", "https://www.reddit.com/r/x/google_releases/"]
    assert {j["origin"] for j in jobs} == {"daily/2026/10/2026-10-22.typ"}
    # Same id as the app's SharedArticle: sha1 of the exact URL.
    import hashlib
    assert (vault / "_system/jobs/articles" /
            (hashlib.sha1(b"https://github.com/VERT-sh/VERT").hexdigest() + ".json")).exists()
    assert enrich.collect_links(vault, now=now) == 0  # never re-queued


def test_collect_links_off_by_default(tmp_path):
    vault, note = vault_with(tmp_path)
    note.write_text("+ https://github.com/x/y\n", encoding="utf-8")
    os.utime(note, (0, 0))
    assert enrich.collect_links(vault) == 0


def test_plain_text_marker_prefix_is_found_without_the_model():
    markers = [{"id": "fx", "title": "fixit", "examples": [], "not": ["fixit rejected line"]}]
    lines = [(1, "\\- 23:08 fixit search is slow"), (2, "- Fixit: paste fails"),
             (3, "fixity of the theory"), (4, "- fixit rejected line"),
             (5, '#tylog.ref-note("fx")[fixit] already linked'), (6, "see fixit later")]
    reply = json.dumps({"mentions": [], "keywords": [], "markers": []})
    assert enrich.parse_reply(reply, lines, markers)[2] == [
        {"line": 1, "marker": "fx"}, {"line": 2, "marker": "fx"}]


def test_body_lines_voice_note_keeps_transcript_not_translations():
    text = (
        '#show: tylog.note.with(\n  kind: "audio",\n)\n= Audio\n\n'
        '#tylog.attachment("/assets/a.m4a", kind: "audio")[a.m4a]\n\n== Transcript\n\n'
        '- 00:00 Привет, Анна!\n== Translation en\n\n- 00:00 Hello, Anna!\n'
    )
    assert [line for _, line in enrich.body_lines(text)] == ["- 00:00 Привет, Анна!"]


def test_body_lines_screenshot_keeps_description_and_text_not_image():
    text = ('#show: tylog.note.with(\n  kind: "screenshot",\n)\n\n'
            '#image("/assets/s.webp", width: 100%)\n\n== Description\n\nA map.\n\n== Text\n\nCafé Dias\n')
    assert [line for _, line in enrich.body_lines(text)] == ["A map.", "Café Dias"]


def test_chat_asks_for_short_json_without_thinking(monkeypatch):
    # Thinking on made a day take ~80 s instead of ~3 s on Ornith 35b.
    sent = {}

    class Reply:
        def __enter__(self): return self
        def __exit__(self, *args): return False
        def read(self): return json.dumps({"choices": [{"message": {"content": "{}"}}]}).encode()

    def urlopen(request, timeout):
        sent.update(json.loads(request.data))
        return Reply()

    monkeypatch.setattr(enrich, "urlopen", urlopen)
    monkeypatch.setattr(enrich.client, "connection_credentials", lambda connection: ("http://studio/v1", ""))
    monkeypatch.setattr(enrich.client, "probe_connection", lambda base, key: {"loaded": ["m"]})
    connection = {"id": "studio", "url": "http://studio/v1"}
    enrich.make_chat({"connection": "studio", "model": "m"}, [connection])([])
    assert sent["chat_template_kwargs"] == {"enable_thinking": False}
    assert sent["reasoning_effort"] == "none"
    assert sent["response_format"] == {"type": "json_object"}
    assert sent["max_tokens"] == enrich.MAX_REPLY_TOKENS


def test_fallback_connection_uses_its_own_model(monkeypatch):
    # The Mac's Ollama has gemma4:12b, not the studio model: a down studio falls back to the Mac's model.
    sent = []

    class Reply:
        def __enter__(self): return self
        def __exit__(self, *args): return False
        def read(self): return json.dumps({"choices": [{"message": {"content": "{}"}}]}).encode()

    def urlopen(request, timeout):
        if "studio" in request.full_url:
            raise OSError("studio down")
        sent.append(json.loads(request.data)["model"])
        return Reply()

    monkeypatch.delenv("ANTHORUM_LLM_MODEL", raising=False)
    monkeypatch.setattr(enrich, "urlopen", urlopen)
    monkeypatch.setattr(enrich.client, "connection_credentials", lambda connection: (connection["url"], ""))
    monkeypatch.setattr(enrich.client, "probe_connection",
                        lambda base, key: {"loaded": ["big", "gemma4:12b", "fallback"]})
    connections = [{"id": "studio", "url": "http://studio/v1"},
                   {"id": "mac", "url": "http://mac/v1", "model": "gemma4:12b"},
                   {"id": "other", "url": "http://other/v1"}]
    task = {"priority": ["studio", "mac"], "model": "big", "fallback_model": "fallback"}
    assert enrich.make_chat(task, connections)([])[1:] == ("gemma4:12b", "mac")
    task["priority"] = ["studio", "other"]
    assert enrich.make_chat(task, connections)([])[1:] == ("fallback", "other")
    assert sent == ["gemma4:12b", "fallback"]


def test_prompt_keeps_distinguishing_words_in_equipment_surface():
    assert enrich.PROMPT_VERSION == 8
    assert "yellow Quest 3" in enrich.SYSTEM_PROMPT and "bracket index" in enrich.SYSTEM_PROMPT
    assert "class|lab|research|take-home|consultation" in enrich.SYSTEM_PROMPT


def test_research_purpose_is_accepted():
    reply = json.dumps({"mentions": [{"surface": "Quest 3", "type": "equipment", "line": 1}],
                        "loans": [{"line": 1, "borrower": "José", "purpose": "research"}]})
    assert enrich.parse_reply(reply, [(1, "José uses Quest 3 for research")])[3] == [
        {"line": 1, "borrower": "José", "purpose": "research"}]


def test_domain_mention_types_are_sorted_and_exclude_core_types(tmp_path):
    folder = tmp_path / "_system/settings/ontology"
    folder.mkdir(parents=True)
    (folder / "techlab.json").write_text(json.dumps({"schema": 1, "classes": {
        "lab": {"is_a": "place"}, "room": {"is_a": "place"},
        "booking": {"is_a": "event"}, "fablab": {"is_a": "lab"},
        "loop": {"is_a": "loop"}, "place": {"is_a": "thing"},
        "event": {"is_a": "thing"}}}))
    assert enrich.domain_mention_types(tmp_path) == ["booking", "fablab", "lab", "room"]
    assert enrich.domain_mention_types(tmp_path / "no-ontology") == []


def test_domain_mention_parse_reply_accepts_domain_types():
    reply = json.dumps({"mentions": [{"surface": "FabLab", "type": "lab", "line": 3}]})
    parsed = enrich.parse_reply(reply, [(3, "FabLab visit")], domain_types=["lab"])
    assert len(parsed) == 4
    assert parsed[0][0]["type"] == "lab"
    assert enrich.parse_reply(reply, [(3, "FabLab visit")])[0][0]["type"] == "topic"
    other = json.dumps({"mentions": [{"surface": "FabLab", "type": "unknown", "line": 3}]})
    assert enrich.parse_reply(other, [(3, "FabLab visit")], domain_types=["lab"])[0][0]["type"] == "topic"


def test_domain_mention_build_messages_include_extra_types():
    messages = enrich.build_messages([(3, "FabLab visit")], [], (), domain_types=["lab", "room"])
    assert 'EXTRA MENTION TYPES: ["lab", "room"]' in messages[1]["content"]
    assert "type may also be one of EXTRA MENTION TYPES" in messages[0]["content"]


def test_domain_mention_build_messages_without_types_are_unchanged():
    lines, candidates, markers = [(3, "FabLab visit")], [], ()
    assert enrich.build_messages(lines, candidates, markers, domain_types=()) == enrich.build_messages(
        lines, candidates, markers)
    assert enrich.SYSTEM_PROMPT == enrich.build_messages(lines, candidates)[0]["content"]


@pytest.mark.parametrize("with_ontology,expected", [(True, "lab"), (False, "topic")])
def test_domain_mention_run_once_writes_expected_type(tmp_path, with_ontology, expected):
    vault, note = vault_with(tmp_path)
    note.write_text("= Day\n\nFabLab visit\n", encoding="utf-8")
    os.utime(note, (0, 0))
    if with_ontology:
        folder = vault / "_system/settings/ontology"
        folder.mkdir(parents=True)
        (folder / "techlab.json").write_text(json.dumps({"schema": 1, "classes": {
            "lab": {"is_a": "place"}}}))

    def chat(messages):
        return json.dumps({"mentions": [{"surface": "FabLab", "type": "lab", "line": 3}]}), "m", "c"

    assert enrich.run_once(vault, chat=chat, state_path=tmp_path / "s.json") == 1
    out = enrich_store.read(vault, "daily/2026/10/2026-10-22.typ")
    assert out["mentions"][0]["type"] == expected


def test_domain_mention_prompt_version_stays_at_eight():
    assert enrich.PROMPT_VERSION == 8


def test_record_keeps_the_full_request_key(tmp_path):
    vault, note = vault_with(tmp_path)
    sent = []

    def chat(messages):
        sent.append(messages)
        return json.dumps({"mentions": [], "keywords": []}), "model-a", "c"

    assert enrich.run_once(vault, chat=chat, state_path=tmp_path / "s.json") == 1
    out = enrich_store.read(vault, "daily/2026/10/2026-10-22.typ")
    # The rendered request (lines, candidates, markers) plus the model that answered.
    assert out["request_sha"] == enrich.request_sha(sent[0])
    assert out["model"] == "model-a"


def test_reviewed_record_is_kept_when_overwritten(tmp_path):
    vault, note = vault_with(tmp_path)

    def chat(messages):
        return json.dumps({"mentions": [], "keywords": []}), "m", "c"

    assert enrich.run_once(vault, chat=chat, state_path=tmp_path / "s.json") == 1
    first = enrich_store.read(vault, "daily/2026/10/2026-10-22.typ")
    ledger = vault / "_system/enrich/feedback"
    ledger.mkdir(parents=True)
    (ledger / "dev.jsonl").write_text(json.dumps(
        {"decision": "accept", "surface": "Катя", "entity": "k", "note": first["note"],
         "at": "2026-10-23", "reviewed": first["request_sha"]}) + "\n", encoding="utf-8")
    note.write_text(note.read_text(encoding="utf-8") + "\nmore\n", encoding="utf-8")
    os.utime(note, (0, 0))
    assert enrich.run_once(vault, chat=chat, state_path=tmp_path / "s.json") == 1
    kept = vault / "_system/enrich/reviewed" / f"{first['request_sha']}.json"
    assert json.loads(kept.read_text()) == first
    assert enrich_store.read(vault, "daily/2026/10/2026-10-22.typ")["request_sha"] != first["request_sha"]
