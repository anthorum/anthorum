"""Work says what it found and learned, and the next session is told."""
import subprocess

import lessons
import roadmap

BOTH = "Fix\n\nFound: nothing\nLearned: nothing\n"


def test_code_needs_both_lines_and_other_files_none():
    found, learned = lessons.problems(["lib/a.dart"], ["Fix"], set())
    assert "Found: nothing" in found and "Learned: nothing" in learned
    for path in ("tool/a.py", ".github/workflows/ci.yml", "Makefile"):
        assert len(lessons.problems([path], ["Fix"], set())) == 2, path
    assert lessons.problems(["docs/plans/activity-plan.md", "docs/roadmap/a.typ"], ["Plan"], set()) == []
    assert lessons.problems(["lib/a.dart"], [BOTH], set()) == []
    assert lessons.problems(["lib/a.dart"], ["A\n\nFound: nothing", "B\r\n\r\nLearned: a trap\r\n"], set()) == []


def test_a_placeholder_or_a_word_in_a_sentence_is_no_answer():
    for text in ("Learned: <one sentence>", "Learned:", "We Learned: much", "Learned:\n\nCo-Authored-By: x"):
        assert len(lessons.problems(["lib/a.dart"], ["Found: nothing", text], set())) == 1, text


def test_what_was_found_is_in_the_plan():
    def check(line):
        return lessons.problems(["lib/a.dart"], [f"{line}\nLearned: nothing"], {"ID.1", "RC.2"})
    assert check("Found: ID.1, RC.2 (a hang)") == []
    assert "ID.9" in check("Found: ID.1, ID.9")[0]
    assert "names no task" in check("Found: the list is slow")[0]
    assert "names no task" in check("Found: nothing works on Linux")[0]


def test_a_long_lesson_goes_on_indented():
    assert lessons.said("Learned: one\n  two\nCo-Authored-By: x") == [("Learned", "one two")]


def test_a_finding_becomes_an_idea_with_the_next_id():
    tracker = "## Ideas (ID)\n\n- [ ] `idea` ID.7 Old\n- [x] `G7` ID.12 Done\n\n## Next part\n\n- [ ] `G1` A.1 Other\n"
    after, tid = lessons.add_found(tracker, "The list\nis slow", "2026-12-30")
    assert tid == "ID.13"
    assert "ID.12 Done\n- [ ] `idea` ID.13 The list is slow (found 2026-12-30)\n\n## Next part" in after
    assert roadmap.problems(after) == []
    lessons.add_found(roadmap.TRACKER.read_text(encoding="utf-8"), "x", "2026-12-30")  # the real plan has its section


def test_git_gives_the_lessons_back(tmp_path):
    def git(*args):
        subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false",
                        "-c", "core.hooksPath=/dev/null", *args], cwd=tmp_path, check=True, capture_output=True)
    git("init", "-q")
    for message in ("One\n\nLearned: a cold build hides the fault", BOTH, "Two\n\nLearned: git keeps it"):
        git("commit", "-q", "--allow-empty", "-m", message)
    assert [words for _, _, words in lessons.history(tmp_path)] == ["git keeps it", "a cold build hides the fault"]
    assert lessons.history(tmp_path / "none") == []
