import json

import pytest

import label_links


def row(note, surface, candidates, **extra):
    return {"note": note, "surface": surface, "type": "person", "line": 1,
            "context": f"Met {surface} </script>", "before": "", "after": "", "candidates": candidates,
            "choices": [{"id": id, "title": id, "kind": "person", "path": f"{id}.typ"} for id in candidates],
            "entity": None, **extra}


ROWS = [row("daily/a.typ", "Ann", ["ann-b", "ann-c"]),
        row("daily/b.typ", "ann", ["ann-c", "ann-b"]),
        row("daily/c.typ", "Ann", ["ann-b", "ann-d"]),
        row("daily/d.typ", "Bo", ["bo", "bob"], entity="bo")]


def test_same_name_and_choices_are_one_question():
    groups = label_links.questions(ROWS)
    assert sorted(len(group) for group in groups) == [1, 2]
    assert groups == label_links.questions(list(ROWS))


def test_page_holds_the_text_as_data(tmp_path):
    gold, out = tmp_path / "gold.jsonl", tmp_path / "page.html"
    gold.write_text("\n".join(map(json.dumps, ROWS)))
    assert label_links.main(["page", str(gold), str(out)]) == 0
    text = out.read_text()
    assert text.count("</script>") == 1
    assert "@DATA@" not in text


def test_merge_fills_answers_and_refuses_a_stranger(tmp_path):
    gold, answers, out = (tmp_path / name for name in ("g", "a", "o"))
    gold.write_text("\n".join(map(json.dumps, ROWS)))
    answers.write_text(json.dumps({"daily/a.typ\nAnn": "ann-c", "daily/c.typ\nAnn": "none"}))
    label_links.main(["merge", str(gold), str(answers), str(out)])
    assert [r["entity"] for r in label_links.read_rows(out)] == ["ann-c", None, "none", "bo"]
    with pytest.raises(ValueError):
        label_links.merge(label_links.read_rows(gold), {"daily/a.typ\nAnn": "zed"})
