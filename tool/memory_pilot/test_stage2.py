"""Tests for the memory pilot's stage 2 builder and run log parsing."""

import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import run  # noqa: E402
import stage2  # noqa: E402


def test_strip_code_drops_comments_and_strings():
    src = "final a = 'x // y'; // note\n/* b */ int c = r'\\d'; var d = '''\nmulti ${e}\n''';"
    out = stage2.strip_code(src)
    assert "note" not in out and "b" not in out.split("int")[0]
    assert "multi" not in out and "e" not in stage2.identifiers(src)
    assert {"a", "c", "d"} <= stage2.identifiers(src)


def test_parse_signature_kinds():
    p = stage2.parse_signature
    assert p("List<TaskRef> openLoanTasks(VaultIndex index)") == (["openLoanTasks"], ["index"])
    assert p("({String open, String inner})? typstCellWrapper(String body)") == (
        ["typstCellWrapper"], ["body"])
    assert p("const Card({required this.line, this.taskId})") == (
        ["Card"], ["{}line", "{}taskId"])
    assert p("final String? taskId") == (["taskId"], [])
    assert p("String? get reason") == (["reason"], [])
    assert p("class LabResult extends Object") == (["LabResult"], [])
    assert p("foo(bar: 1)") == ([], [])
    assert p("return x") == ([], [])


def test_declarations_skip_bodies_and_locals():
    src = """
class A {
  final int x;
  const A({required this.x});
  int twice(int y) {
    final local = y * 2;
    return local;
  }
  String get name => 'a';
}
int top(String s) => s.length;
"""
    sigs = {d["sig"]: d["host"] for d in stage2.declarations(src)}
    assert "final int x" in sigs and sigs["final int x"] == "class A"
    assert "int twice(int y)" in sigs
    assert "String get name" in sigs
    assert sigs["int top(String s)"] is None
    assert not any("local" in s for s in sigs)


def test_api_for_lists_new_public_declarations_the_tests_use():
    base = {"lib.dart": "class A {\n  void run({int a = 0}) {}\n}\nint old() => 1;\n"}
    sol = {"lib.dart": (
        "class A {\n  void run({int a = 0, bool fast = false}) {}\n"
        "  int _hidden() => 2;\n}\n"
        "int old() => 1;\n"
        "List<int> fresh(String s) => [];\n"
        "int unused() => 3;\n"
        "class _Private { final int z = 0; }\n")}
    api = stage2.api_for(base, sol, {"fresh", "fast", "run", "_hidden", "z"})
    assert "List<int> fresh(String s)" in api
    assert "class A: void run({int a = 0, bool fast = false})" in api
    assert not any("unused" in a or "_hidden" in a or "_Private" in a for a in api)


def test_hidden_text_names_no_test_file():
    task = {"text": "Task: do it.\n\nThe tests that describe the wanted behaviour "
                    "are already in the working tree: packages/tylog_core/test/x_test.dart."}
    text = stage2.hidden_text(task, ["int f()"])
    assert "x_test.dart" not in text and "- int f()" in text
    assert text.startswith("Task: do it.")


def test_usage_from_claude_result_wins():
    log = "\n".join(json.dumps(e) for e in [
        {"type": "assistant", "message": {"id": "m1", "usage": {
            "input_tokens": 5, "cache_read_input_tokens": 100, "output_tokens": 7},
            "content": [{"type": "tool_use"}]}},
        {"type": "result", "usage": {"input_tokens": 10, "cache_read_input_tokens": 990,
                                     "output_tokens": 40}},
    ])
    u = run.usage_from(log)
    assert u["input_tokens"] == 1000 and u["output_tokens"] == 40
    assert u["steps"] == 1 and u["usage_from"] == "result"


def test_usage_from_claude_timeout_sums_messages():
    log = "\n".join(json.dumps(e) for e in [
        {"type": "assistant", "message": {"id": "m1", "usage": {
            "input_tokens": 2, "cache_read_input_tokens": 98, "output_tokens": 5},
            "content": [{"type": "text"}]}},
        {"type": "assistant", "message": {"id": "m1", "usage": {
            "input_tokens": 2, "cache_read_input_tokens": 98, "output_tokens": 9},
            "content": [{"type": "tool_use"}]}},
        {"type": "assistant", "message": {"id": "m2", "usage": {
            "input_tokens": 3, "cache_creation_input_tokens": 197, "output_tokens": 11},
            "content": [{"type": "tool_use"}]}},
    ])
    u = run.usage_from(log)
    assert u["input_tokens"] == 300 and u["output_tokens"] == 20
    assert u["steps"] == 2 and u["usage_from"] == "messages"


def test_usage_from_codex_events_unchanged():
    log = "\n".join(json.dumps(e) for e in [
        {"type": "item.completed", "item": {"type": "command_execution"}},
        {"type": "turn.completed", "usage": {"input_tokens": 900, "output_tokens": 30}},
    ])
    u = run.usage_from(log)
    assert (u["input_tokens"], u["output_tokens"], u["steps"]) == (900, 30, 1)


def test_not_started_only_for_an_error_with_no_tokens():
    assert run.not_started(1, {"input_tokens": 0})
    assert not run.not_started(0, {"input_tokens": 0})
    assert not run.not_started(None, {"input_tokens": 0})
    assert not run.not_started(1, {"input_tokens": 5000})
