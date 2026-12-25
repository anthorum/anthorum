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
