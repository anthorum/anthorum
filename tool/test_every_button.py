import every_button as eb

PAGE = {"event": "page", "page": "p1", "kind": "HomeScreen>DevicesPage|More|", "path": [["button|More|3", "tap"]]}
PRESS = {"event": "press", "id": "k\tbutton|A|1\ttap", "label": "A"}
DONE = {"event": "done", "id": "k\tbutton|A|1\ttap", "label": "A", "result": "typed"}


def test_a_press_without_an_end_is_a_death():
    assert eb.deaths([PRESS, DONE]) == []
    assert eb.deaths([PRESS, PAGE, PRESS, DONE, PRESS]) == [PRESS, PRESS]


def test_a_page_is_found_by_its_class():
    assert eb.starts([PAGE], ["DevicesPage"]) == [PAGE["path"]]
    assert eb.starts([PAGE], ["Devices"]) == []


def test_the_summary_says_when_there_is_no_report():
    text = eb.summary([PRESS])
    assert "did not get to the end" in text and "The app died after (1)" in text


def test_a_cut_line_is_left_out(tmp_path):
    file = tmp_path / "results.jsonl"
    file.write_text('{"event": "page"}\n{"event": "pre')
    assert eb.events(file) == [{"event": "page"}]


def test_problems_from_before_a_restart_are_kept():
    first, again = {"event": "start", "checks": True}, {"event": "start", "checks": False}
    none = {"event": "checks", "checks": {}}
    assert "died or hung in the checks" in eb.problems([first, again, none, PRESS, DONE])[0]
    assert "did not end" in eb.problems([first])[0]
    bad = [first, {"event": "checks", "checks": {"undo": "no button", "search": None}}, PRESS, DONE | {"result": "PROBLEM: no keyboard"}]
    assert eb.problems(bad + [PRESS, again, none]) == ["CHECK undo: no button", "k: A: PROBLEM: no keyboard"]


def test_another_app_in_front_is_seen():
    line = "    mResumedActivity: ActivityRecord{4e5ff7d u0 com.example.translate/.copydrop.TapActivity t92319}"
    assert eb.front_app(line) == "com.example.translate"
    assert eb.front_app("") is None


def test_a_lost_page_is_named_with_the_reason_unless_it_was_opened_later():
    gone = {"event": "unreached", "page": "p1", "why": 'no "button|More|3" on HomeScreen||'}
    assert eb.lost([PAGE, gone]) == ['HomeScreen>DevicesPage|More|: no "button|More|3" on HomeScreen||']
    assert eb.lost([PAGE, gone, DONE | {"page": "p1"}]) == []
    assert "Pages not opened again (1)" in eb.summary([PAGE, gone])
