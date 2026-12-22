import importlib.util
import json
from pathlib import Path

spec = importlib.util.spec_from_file_location("brief", Path(__file__).with_name("brief.py"))
brief = importlib.util.module_from_spec(spec)
spec.loader.exec_module(brief)

ANSWER = """Memory for "board colour" in me/app:
Decisions the user accepted (sources checked against the repo map):
- [changed] Board cards keep one colour for each status. · fact-1-a
  why: Colours must mean one thing.
  changed: me/app:lib/board.dart
- [same] A board opens in a second. · fact-2-b
Repo map:
- [same] not a decision · fact-3-c
"""


def board_and_tracker():
    return (brief.roadmap.COPY.read_text(encoding="utf-8"), brief.roadmap.TRACKER.read_text(encoding="utf-8"))


def test_only_decisions_that_share_two_words():
    assert brief.decisions(ANSWER, "board colour") == [
        "- Board cards keep one colour for each status. (cited file changed since) Why: Colours must mean one thing."]
    assert len(brief.decisions(ANSWER, "board")) == 2


def test_nothing_when_nothing_matches():
    text = brief.brief("zebra crossing", *board_and_tracker(), ask=lambda _: "No accepted decisions match.")
    assert text == ""


def test_a_task_comes_with_its_decisions_and_stays_short():
    asked = []
    text = brief.brief("FAST.2", *board_and_tracker(), ask=lambda w: asked.append(w) or ANSWER * 40)
    assert text.startswith("FAST.2 ") and len(text) <= brief.LIMIT
    assert asked == ["Checks run side by side, under 15 minutes"]


def test_no_words_show_the_goals_without_asking_for_decisions():
    text = brief.brief("", *board_and_tracker(), ask=None)
    assert "Goals in progress:" in text and "Can start now:" in text and len(text) <= brief.LIMIT


def test_the_session_start_hook_runs_the_brief():
    settings = json.loads((brief.ROOT / ".claude/settings.json").read_text(encoding="utf-8"))
    assert "tool/brief.py" in settings["hooks"]["SessionStart"][0]["hooks"][0]["command"]
