import importlib.util
import json
from pathlib import Path

import pytest

spec = importlib.util.spec_from_file_location("brief", Path(__file__).with_name("brief.py"))
brief = importlib.util.module_from_spec(spec)
spec.loader.exec_module(brief)

HELD = brief.held
FOUND = [("- Board cards keep one colour for each status. (cited file changed since)", "Colours must mean one thing."),
         ("- A board opens in a second.", "")]


@pytest.fixture
def desk(tmp_path, monkeypatch):
    """A folder with decisions, a checkout with the file they cite, and a way to add one."""
    memory, root = tmp_path / "memory", tmp_path / "checkout"
    (memory / brief.FACTS).mkdir(parents=True)
    (memory / "_system/decisions").mkdir(parents=True)
    (root / "lib").mkdir(parents=True)
    (root / "lib/a.dart").write_text("void a() {}\n")
    monkeypatch.setenv("ANTHORUM_MEMORY", str(memory))
    monkeypatch.delenv("CI", raising=False)
    monkeypatch.setattr(brief, "held", lambda folder: set())

    def add(name, decision="accepted", cite="lib/a.dart", repo=brief.REPO, **more):
        fact = {"statement": f"Decision {name}.", "reason": "Ça va", "cites": [f"{repo}@0a1b2c3:{cite}"],
                "cite_shas": [brief.answers.digest(root / "lib/a.dart")], "recorded_at": f"2026-12-2{name[-1]}", **more}
        (memory / brief.FACTS / f"{name}.typ").write_text(brief.answers.note(name, name, "fact", fact))
        with (memory / "_system/decisions/facts.jsonl").open("a") as log:
            log.write(json.dumps({"fact": name, "decision": decision, "hash": brief.content_hash(fact)}) + "\n")
    return memory, root, add


def test_only_what_the_owner_accepted_as_it_stands(desk):
    memory, root, add = desk
    add("f1")
    add("f2", valid_until="2026-01-01")
    add("f3", repo="made/up")
    add("f4")
    add("f4", "retracted")
    add("f5")
    edited = memory / brief.FACTS / "f5.typ"
    edited.write_text(edited.read_text().replace("Decision f5", "Something else"))
    add("f6", cites=["note:n1"], cite_shas=[""])
    assert brief.decisions(root) == [("- Decision f6.", "Ça va"), ("- Decision f1.", "Ça va")]


def test_a_list_that_nobody_added_to_for_a_week_says_so(desk):
    memory, _, add = desk
    add("f2")
    add("f9", repo="made/up")
    day = brief.datetime.date
    assert brief.behind(memory, day(2026, 12, 28)) == ""
    proposal = (memory / brief.FACTS / "f2.typ").read_text().replace("2026-12-22", "2026-12-28")
    (memory / brief.FACTS / "f8.typ").write_text(proposal)
    assert "of 2026-12-22, 1 proposed" in brief.behind(memory, day(2026, 12, 29))


def test_a_changed_or_missing_source_is_named(desk):
    _, root, add = desk
    add("f1")
    add("f2", cite="lib/gone.dart")
    (root / "lib/a.dart").write_text("void b() {}\n")
    assert [said for said, _ in brief.decisions(root)] == [
        "- Decision f2. (its source is gone, check it)", "- Decision f1. (cited file changed since)"]


def test_a_decision_whose_passage_changed_is_left_out(desk, monkeypatch):
    memory, root, add = desk
    add("f1")
    add("f2", cites=["note:n1"], cite_shas=["0" * 16])
    monkeypatch.setattr(brief, "held", HELD)
    monkeypatch.setattr(brief.shutil, "which", lambda name: "anthorum")
    answer = brief.subprocess.CompletedProcess([], 0, "f2 [accepted] Decision f2.\n  held back: note:n1 is gone\n", "")
    monkeypatch.setattr(brief.subprocess, "run", lambda *args, **more: answer)
    assert [said for said, _ in brief.decisions(root)] == ["- Decision f1."]
    answer.returncode = 1
    assert "could not check its note" in brief.decisions(root)[0][0]
    (memory / "_system/decisions/facts-copied.txt").write_text("2026-12-30")
    assert brief.decisions(root)[0][0] == "- Decision f2."


def test_the_hash_is_the_one_the_app_writes():
    # From a run of `anthorum facts add` on a made-up record.
    assert brief.content_hash({
        "statement": 'Say "no" once — ça va', "reason": "A \\ path", "cites": ["made/up:lib/a.dart"],
        "valid_from": "2026-01-01", "valid_until": "2027-07-01"}) == \
        "190d1711e08f4d84a81182c27b6eabd09f792d7722a692a081063fc5d458ef4a"


def test_never_in_ci(desk, monkeypatch):
    desk[2]("f1")
    monkeypatch.setenv("CI", "true")
    assert brief.decisions(desk[1]) is None


def test_a_proposal_waits_and_is_not_a_decision(desk):
    memory, root, _ = desk
    name = brief.remember('Say "no" once', "It is kept", ["lib/a.dart"], "PR 1", "me", root, said="No, once")
    kept = brief.answers.read(memory / brief.FACTS / f"{name}.typ")
    assert kept["statement"] == 'Say "no" once' and kept["cite_shas"] == [brief.answers.digest(root / "lib/a.dart")]
    assert kept["said"] == "No, once"
    assert brief.decisions(root) == []
    for cites, source in ([], "PR 1"), (["lib/a.dart"], ""), (["lib/none.dart"], "PR 1"), (["lib/a.dart"], "PR 2"):
        with pytest.raises(ValueError):
            brief.remember('Say "no" once', "", cites, source, "me", root)
    (memory / ".anthorum").mkdir()
    with pytest.raises(ValueError, match="is a vault"):
        brief.remember("Another", "", ["lib/a.dart"], "PR 1", "me", root)


def board_and_tracker():
    return (brief.roadmap.COPY.read_text(encoding="utf-8"), brief.roadmap.TRACKER.read_text(encoding="utf-8"))


def test_only_decisions_that_share_two_words():
    assert brief.about(FOUND, "board colour") == [
        "- Board cards keep one colour for each status. (cited file changed since) Why: Colours must mean one thing."]
    assert len(brief.about(FOUND, "board")) == 2


def test_nothing_when_nothing_matches():
    assert brief.brief("zebra crossing", *board_and_tracker(), ask=lambda: FOUND, learned=list) == ""


def test_a_task_comes_with_its_decisions_and_stays_short():
    found = [("- Checks run side by side.", "Time")] * 100
    text = brief.brief("FAST.2", *board_and_tracker(), ask=lambda: found, learned=list)
    assert text.startswith("FAST.2 ") and "- Checks run side by side. Why: Time" in text and len(text) <= brief.LIMIT


def test_the_start_shows_the_plan_and_all_decisions():
    text = brief.brief("", *board_and_tracker(), ask=lambda: FOUND, learned=list)
    assert "Now (" in text and "Next (" in text and "Later (" in text
    assert text.endswith("\n".join([brief.DECIDED, *(said for said, _ in FOUND)]))
    assert brief.DECIDED not in brief.brief("", *board_and_tracker(), ask=lambda: None, learned=list)
    long = brief.every([("- " + "x" * 98, "")] * 100)
    assert len(long) < brief.LIST + 100 and long.count("xx\n") + int(long.split("\n")[-1].split()[0]) == 100


def test_the_session_start_hook_runs_the_brief():
    settings = json.loads((brief.ROOT / ".claude/settings.json").read_text(encoding="utf-8"))
    assert "tool/brief.py" in settings["hooks"]["SessionStart"][0]["hooks"][0]["command"]


def test_a_session_is_told_what_earlier_work_learned():
    learned = [("2026-12-30", "abc1234", "A sync conflict keeps the older snapshot"), ("2026-12-29", "def5678", "Goldens need a Mac")]
    start = brief.brief("", *board_and_tracker(), lambda: [], lambda: learned)
    assert "Goldens need a Mac (2026-12-29, def5678)" in start
    asked = brief.brief("sync conflict", *board_and_tracker(), lambda: [], lambda: learned)
    assert "older snapshot" in asked and "Goldens" not in asked
    assert "Learned" not in brief.brief("", *board_and_tracker(), lambda: [], lambda: [])


def test_a_failed_night_says_who_has_it():
    assert brief.night_line("") == ""
    nobody = brief.night_line("0 https://example.org/issues/1")
    assert "NOBODY HAS IT" in nobody and "write on the issue that you take it" in nobody and nobody.endswith("issues/1\n\n")
    taken = brief.night_line("2 https://example.org/issues/1")
    assert "NOBODY" not in taken and "a session wrote that it has it" in taken


def test_faults_between_parts_say_who_has_them():
    assert brief.parts_line([]) == ""
    both = brief.parts_line(["0 https://example.org/issues/3", "1 https://example.org/issues/4"])
    nobody, taken = both.strip().split("\n\n")
    assert "NOBODY HAS THEM" in nobody and nobody.endswith("issues/3") and taken.endswith("issues/4")
