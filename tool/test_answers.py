import pytest

import answers


@pytest.fixture
def desk(tmp_path, monkeypatch):
    (tmp_path / "memory/notes/records").mkdir(parents=True)
    (tmp_path / "repo/lib").mkdir(parents=True)
    (tmp_path / "repo/lib/a.dart").write_text("one")
    monkeypatch.setenv("ANTHORUM_MEMORY", str(tmp_path / "memory"))
    return tmp_path / "repo"


def test_an_answer_comes_back_as_it_was_and_turns_old(desk):
    said = 'It is "quoted" in lib/a.dart:12\n\nand a back\\slash, (brackets)'
    assert answers.save('Who writes "x"?', said, "claude", desk)
    note = answers.same('who writes "x"', desk)
    assert note["question"] == 'Who writes "x"?' and note["answer"] == [s for s in said.split("\n") if s]
    (desk / "lib/a.dart").write_text("two")
    assert answers.same('Who writes "x"?', desk) is None
    assert "OLD, changed since: lib/a.dart" in answers.show(answers.near('Who writes "x"?', desk)[0])


def test_one_other_word_is_another_question(desk):
    answers.save("Which code does not write lib/a.dart", "lib/a.dart", "claude", desk)
    assert answers.same("Which code does write lib/a.dart", desk) is None
    assert answers.near("Which code does write lib/a.dart", desk)
    assert not answers.near("Something else", desk)


def test_a_newer_answer_replaces_the_old_one(desk):
    answers.save("Where?", "lib/a.dart first", "claude", desk)
    answers.save("where", "lib/a.dart second", "codex", desk)
    assert [n["answer"] for n in answers.kept(desk)] == [["lib/a.dart second"]]


def test_nothing_is_kept_without_a_cited_file_or_a_folder(desk, monkeypatch):
    assert answers.save("Where?", "Somewhere in lib/b.dart", "claude", desk) is None
    monkeypatch.setenv("ANTHORUM_MEMORY", "/nowhere")
    assert answers.save("Where?", "lib/a.dart", "claude", desk) is None and answers.kept(desk) == []
