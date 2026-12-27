"""The habit check: every rule finds a planted case, and only a higher count fails."""
import pytest
from ratchet import RULES, count, problems

CLEAN = {
    "lib/a.dart": "void f() {\n  // showSnack(context, '$error'); print(1);\n  showSnack(context, 'Could not save');\n}\n",
    "packages/anthorum_core/bin/tool.dart": "void main() => print('a command line may print');\n",
}

PLANTED = {
    "Raw errors on screen": [
        "showSnack(context, 'Could not save: $error');",
        "showSnack(\n  context,\n  'Could not save: ${error.message}',\n);",
        "return Text(e.toString());",
        "setState(() => _error = 'Could not record: $e');",
        "return AppEmptyState.error(title: 'No', hint: '$error');",
        "status = 'Vault ($name) failed: $error';",
    ],
    "Errors swallowed whole": [
        "try { f(); } catch (_) {}",
        "try { f(); } catch (_, _) {}",
        "future.catchError((_) {});",
        "try { f(); } on Object { g(); }",
    ],
    "Direct file writes": ["await file.writeAsString(text);", "file.writeAsStringSync(text);"],
    "Bare network clients": ["final client = HttpClient();"],
    "Prints in the app": ["print('here');"],
    "Index compared as an object": [
        "VaultIndex? index;\nif (!identical(oldWidget.index, widget.index)) _read();",
        "VaultIndex? index;\nif (oldWidget.index != widget.index || oldWidget.day != widget.day) {\n  _read();\n}",
        "VaultIndex? _readIndex;\nif (identical(_readIndex, index)) return;",
        "final _kept = Expando<Names>();\nNames of(VaultIndex index) => _kept[index] ??= Names(index);",
    ],
}

FINE = [
    "showSnack(context, errorText(error, doing: 'save the note'));",
    "throw StateError('Bad: $error');",
    "AppLog.instance?.record('save', error, stack);\nfinal x = '$error';",
    "FlutterError.onError = (error) { log('$error'); };",
    "return AppEmptyState.error(title: 'No', hint: 'Try again.', details: '$error');",
    "return Text(rows.map((e) => '${e.key} (${e.value})').join());",
    "try { f(); } on FormatException catch (_) {}",
    "debugPrint('x'); log.print('y');",
    "final client = limitedClient();",
    "log.writeAsStringSync('$line\\n', mode: FileMode.append);",
    "await writeFileAtomic(file, utf8.encode(text));",
    "VaultIndex? index;\nif (!identical(index, _index) || revision != _revision) {\n  read();\n}",
    "VaultIndex index;\nfinal names = index.view('names', () => Names(index));",
    "VaultIndex? vault;\nif (index != _field) return;",
    "if (oldWidget.index != widget.index) scroll();",  # the number of a tab
    "final _kept = Expando<Inputs>();\nfinal VaultIndex index;\n_kept[storage] = read(index);",
]


def test_every_rule_has_planted_cases():
    assert PLANTED.keys() == RULES.keys()


@pytest.mark.parametrize("rule, code", [(rule, code) for rule, codes in PLANTED.items() for code in codes])
def test_a_new_case_fails_and_says_where(rule, code):
    [message] = problems(CLEAN | {"lib/b.dart": f"\n{code}\n"}, CLEAN)
    assert message.startswith(f"{rule}: 0 before, 1 now.")
    assert "new: lib/b.dart:" in message


@pytest.mark.parametrize("code", FINE)
def test_the_right_way_is_not_counted(code):
    assert problems(CLEAN | {"lib/b.dart": code}, CLEAN) == []


def test_moving_or_removing_a_case_passes_and_a_second_one_fails():
    one = CLEAN | {"lib/b.dart": "print(1);\n"}
    assert problems(CLEAN | {"lib/c.dart": "\n\nprint(1);\n"}, one) == []
    assert problems(CLEAN, one) == []
    assert "1 before, 2 now" in problems(CLEAN | {"lib/b.dart": "print(1);\nprint(1);\n"}, one)[0]


def test_tests_and_generated_files_do_not_count():
    texts = {"lib/a.g.dart": "print(1);", "packages/typst_flutter/lib/src/rust/api.dart": "print(1);",
             "packages/button_walk/lib/a.dart": "print(1);\nHttpClient();"}
    assert all(rows.total() == 0 for rows in count(texts)[0].values())
