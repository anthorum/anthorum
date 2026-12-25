import json

import pytest

import nearby

FACT = '''#show: tylog.note.with(
  properties: ("statement": "%s", "cites": ("me/app@0a1b:lib/a.dart#Foo", "note:n1",), "source": "PR 1",),
)
'''


@pytest.fixture
def desk(tmp_path, monkeypatch):
    facts = tmp_path / "notes/records/fact"
    facts.mkdir(parents=True)
    (tmp_path / "_system/decisions").mkdir(parents=True)
    rows = [("f1", "accepted"), ("f2", "accepted"), ("f2", "retracted")]
    for name in ("f1", "f2", "f3"):
        (facts / f"{name}.typ").write_text(FACT % f"Decision {name}.")
    (tmp_path / "_system/decisions/facts.jsonl").write_text(
        "\n".join(json.dumps({"fact": n, "decision": d}) for n, d in rows))
    (tmp_path / "said").mkdir()
    for key, value in {"ANTHORUM_MEMORY": str(tmp_path), "CLAUDE_CODE_SESSION_ID": "s"}.items():
        monkeypatch.setenv(key, value)
    monkeypatch.setattr(nearby.tempfile, "gettempdir", lambda: str(tmp_path / "said"))
    monkeypatch.delenv("CI", raising=False)
    return tmp_path


def test_only_accepted_decisions_about_the_files_and_once(desk):
    assert nearby.decided(["lib/b.dart"]) == []
    assert nearby.decided(["lib/a.dart"]) == ["- Decision f1."]
    assert nearby.decided(["lib/a.dart"]) == []


def test_never_in_ci(desk, monkeypatch):
    monkeypatch.setenv("CI", "true")
    assert nearby.decided(["lib/a.dart"]) == []


@pytest.mark.parametrize("call, files, names", [
    ({"tool_name": "Bash", "tool_input": {"command": "rg -n 'vaultLock|Foo' lib | head; cat AGENTS.md"}},
     ["AGENTS.md"], ["vaultLock"]),
    ({"tool_name": "Grep", "tool_input": {"pattern": "VaultLock\\(", "path": "lib"}}, [], ["VaultLock"]),
    ({"tool_name": "Edit", "tool_input": {"file_path": str(nearby.ROOT / "tool/brief.py")}}, ["tool/brief.py"], []),
    ({"tool_name": "Bash", "tool_input": {"command": "echo someName; git grep plain"}}, [], []),
])
def test_what_a_call_touches(call, files, names):
    assert nearby.touched(call) == (files, names)


def test_a_call_in_another_work_tree_is_read_there(tmp_path):
    root = tmp_path / "tree"
    (root / "tool").mkdir(parents=True)
    nearby.subprocess.run(["git", "init", "-q"], cwd=root, check=True)
    assert nearby.tree({"cwd": str(root)}) == nearby.ROOT, "another project"
    (root / "tool/nearby.py").touch()
    assert nearby.tree({"cwd": str(root / "tool")}) == root
    assert nearby.touched({"tool_input": {"file_path": f"{root}/tool/nearby.py"}}, root)[0] == ["tool/nearby.py"]


def test_what_did_not_fit_comes_the_next_time(desk):
    names = [f"m{i}" for i in range(nearby.MOST + 2)]
    for name in names:
        (desk / f"notes/records/fact/{name}.typ").write_text((FACT % f"Decision {name}.").replace("lib/a", "lib/m"))
    with (desk / "_system/decisions/facts.jsonl").open("a") as log:
        log.writelines("\n" + json.dumps({"fact": n, "decision": "accepted"}) for n in names)
    first, second = nearby.decided(["lib/m.dart"]), nearby.decided(["lib/m.dart"])
    assert len(first) == nearby.MOST and len(second) == 2
    assert {f"- Decision {n}." for n in names} == {*first, *second}
