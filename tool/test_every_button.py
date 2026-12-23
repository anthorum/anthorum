import every_button as eb

PAGE = {"event": "page", "page": "p1", "kind": "HomeScreen>DevicesPage|More|", "path": [["button|More|3", "tap"]]}
PRESS = {"event": "press", "id": "k\tbutton|A|1\ttap", "label": "A"}
DONE = {"event": "done", "id": "k\tbutton|A|1\ttap", "label": "A"}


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
