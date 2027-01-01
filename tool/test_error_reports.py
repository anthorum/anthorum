import datetime
import json

import error_reports


def put(folder, day, tester="K7M-4QD", **more):
    path = folder / f"{day}T101500-{tester}-0a1b2c3d.json"
    path.write_text(json.dumps({"time": f"{day}T10:15:00Z", "tester": tester, "kind": "save", "type": "StateError",
                                "version": "1.0.0+1", "stack": ["f (dart:io:1)", "Page.save (package:anthorum/a.dart:3)"],
                                **more}))
    return path


def test_the_same_trouble_is_one_line_most_testers_first(tmp_path):
    put(tmp_path, "2026-12-01")
    put(tmp_path, "2026-12-02", "ABC-234")
    put(tmp_path, "2026-12-03", kind="freeze\x1b[2J", stack=[])
    (tmp_path / "2026-12-03T101500-ABC-234-ffffffff.json").write_text("{broken")
    (tmp_path / "2026-12-03T101500-ABC-234-eeeeeeee.json").write_text("[" * 199_000)
    first, second = error_reports.groups(error_reports.load(tmp_path))
    assert first[0] == ("save", "StateError", "Page.save (package:anthorum/a.dart:3)")
    assert len(first[1]) == 2
    assert second[0][0] == "freeze [2J"
    assert len(error_reports.load(tmp_path, "ABC-234")) == 1


def test_only_old_reports_are_cleared(tmp_path):
    today = datetime.date(2026, 12, 31)
    old, new = put(tmp_path, "2026-09-01"), put(tmp_path, "2026-12-01")
    other = tmp_path / "2026-01-01 holiday.json"
    other.write_text("{}")
    assert error_reports.tidy(tmp_path, today) == 1
    assert not old.exists() and new.exists() and other.exists()
    assert error_reports.tidy(tmp_path / "none", today) == 0
