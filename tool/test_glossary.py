import json

import glossary

WORDS = {"board": {"match": "boards?", "ignore": ["lib/q.dart :: ^query "], "meanings": {
    "GitHub board": ["lib/mixed.dart :: GitHub"], "Whiteboard": ["lib/mixed.dart"]}}}


def texts(code):
    return [text for _, before, text in glossary.strings(code) if glossary.is_read(before, text)]


def test_every_use_in_the_app_has_a_meaning():
    words = json.loads(glossary.WORDS.read_text(encoding="utf-8"))
    found = glossary.uses(glossary.ROOT, words)
    assert glossary.unknown(found) == []


def test_only_texts_a_person_reads():
    assert texts("""
import 'My board.dart';
// 'Comment board'
/* "Block board" */
Text('New board'); Key('Board key'); throw StateError('Bad board');
showSnack(
  context, "It's a board");
final id = 'board'; final re = RegExp(
  r'^Board $');
""") == ["New board", "It's a board"]


def test_strings_inside_strings_and_over_lines():
    assert texts(r"""Text('Open ${one ? 'Board' : names['x']} now');""") == ["Open … now", "Board"]
    assert texts("Text('''One\nboard''');") == ["One\nboard"]
    assert texts(r"""Text('It\'s a board'); Text(r'A\'); Text('Last board');""") == [
        "It's a board", "A\\", "Last board"]


def test_first_rule_decides_and_a_new_place_is_named(tmp_path):
    lib = tmp_path / "lib"
    lib.mkdir()
    (lib / "mixed.dart").write_text("f('New board');\ng('GitHub board');\n")
    (lib / "new.dart").write_text("f('Score board');\n")
    (lib / "q.dart").write_text("f('query board');\n")
    found = glossary.uses(tmp_path, WORDS)
    assert found["board"]["Whiteboard"] == [("lib/mixed.dart", 1, "New board")]
    assert found["board"]["GitHub board"] == [("lib/mixed.dart", 2, "GitHub board")]
    assert [line.split(": ")[0] for line in glossary.unknown(found)] == ["lib/new.dart:1"]
    assert '"board" means 2 things:' in glossary.report(found)


def test_guides_are_read_for_a_word_that_asks_for_it(tmp_path):
    (tmp_path / "lib").mkdir()
    (tmp_path / "packages").mkdir()
    (tmp_path / "USER_MANUAL.md").write_text(
        "Open the board.\nRun `anthorum board` or read [the guide](docs/board.md).\nGitHub board\n")
    words = {"board": {**WORDS["board"], "guides": True, "meanings": {"GitHub board": ["USER_MANUAL.md :: GitHub"]}}}
    found = glossary.uses(tmp_path, words)
    assert found["board"]["GitHub board"] == [("USER_MANUAL.md", 3, "GitHub board")]
    assert [line.split(": ")[0] for line in glossary.unknown(found)] == ["USER_MANUAL.md:1"]
    assert glossary.uses(tmp_path, WORDS)["board"] == {"GitHub board": [], "Whiteboard": []}


def test_the_tutorial_names_only_what_the_app_shows(tmp_path):
    (tmp_path / "lib").mkdir()
    (tmp_path / "packages").mkdir()
    (tmp_path / "lib" / "a.dart").write_text("Text('New page');\n")
    notes = tmp_path / "assets" / "sample_vault" / "notes"
    notes.mkdir(parents=True)
    (tmp_path / "assets" / "sample_vault" / "board.json").write_text('{"title": "Garden sketch"}')
    (notes / "tour.typ").write_text(
        "Tap *New page*, open *Garden sketch*.\n- *It is yours.* Plain files.\nThen *Share as PDF*.\n")
    assert glossary.tutorial_names(tmp_path) == [
        'assets/sample_vault/notes/tour.typ:3: the tutorial names "Share as PDF", which the app does not show']
    assert glossary.tutorial_names(glossary.ROOT) == []


def test_builders_guides_and_code_blocks_are_not_prose(tmp_path):
    (tmp_path / "lib").mkdir()
    (tmp_path / "packages").mkdir()
    docs = tmp_path / "docs"
    docs.mkdir()
    (docs / "commands.md").write_text("The board command.\n")
    (docs / "guide.md").write_text("```\nanthorum board\n```\nOpen the board.\n")
    words = {"board": {"match": "boards?", "guides": True, "meanings": {}}}
    assert glossary.unknown(glossary.uses(tmp_path, words))[0].startswith("docs/guide.md:4:")
    assert len(glossary.unknown(glossary.uses(tmp_path, words))) == 1
