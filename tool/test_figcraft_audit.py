"""The saved FigCraft file and design/figcraft/rebuild-queue.txt agree (build.py audit --check)."""
import importlib.util
import json
import os
import subprocess
import sys
import zipfile

import pytest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUILD = os.path.join(ROOT, "design", "figcraft", "build.py")


def _build():
    spec = importlib.util.spec_from_file_location("figcraft_build", BUILD)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def test_queue_matches_saved_file():
    run = subprocess.run([sys.executable, BUILD, "audit", "--check"], capture_output=True, text=True)
    assert run.returncode == 0, run.stdout + run.stderr


def test_stamp_states(tmp_path):
    b = _build()
    specs = []
    for path in b.spec_paths()[:3]:
        with open(path) as f:
            specs.append(json.load(f))
    fresh, stale, _missing = specs
    nodes = [{"id": 1, "name": fresh["page"], "type": "page", "children": [2, 3, 4]},
             {"id": 2, "name": fresh["name"], "type": "frame", "pluginData": {b.STAMP_KEY: b.spec_stamp(fresh)}},
             {"id": 3, "name": stale["name"], "type": "frame", "pluginData": {b.STAMP_KEY: "0" * 16}},
             {"id": 4, "name": "Old frame", "type": "frame"}]
    doc = tmp_path / "t.figcraft"
    with zipfile.ZipFile(doc, "w") as z:
        z.writestr("document.json", json.dumps({"pages": [1], "nodes": nodes}))
    states = {name: state for _, name, state in b.audit_rows(str(doc))[0][:3]}
    assert states[fresh["name"]] == "fresh"
    if stale.get("page", b.PAGES[0]) == fresh["page"]:
        assert states[stale["name"]] == "stale"
    assert b.audit_rows(str(doc))[1] == [f"{fresh['page']} / Old frame"]


def test_reads_the_stamp_of_a_file_saved_before_the_rename():
    b = _build()
    assert b._find_stamp({"id": 1, "pluginData": {"tylog.spec": "a" * 16}}) == "a" * 16


def test_stamp_follows_the_spec():
    b = _build()
    with open(b.spec_paths()[0]) as f:
        spec = json.load(f)
    changed = dict(spec, slot=spec.get("slot", 0) + 1)
    assert b.spec_stamp(spec) == b.spec_stamp(json.loads(json.dumps(spec)))
    assert b.spec_stamp(spec) != b.spec_stamp(changed)


def test_another_repository_uses_its_own_folder(tmp_path):
    """FIGCRAFT_PROJECT: the specs, tokens, file and queue of that folder, not of this one."""
    project = tmp_path / "design" / "figcraft"
    (project / "specs").mkdir(parents=True)
    (tmp_path / "design" / "tokens").mkdir()
    with open(os.path.join(ROOT, "design", "tokens", "tokens.json")) as f:
        tokens = json.load(f)
    (tmp_path / "design" / "tokens" / "tokens.json").write_text(json.dumps(tokens))
    (project / "project.json").write_text(json.dumps(
        {"name": "Lab", "file": "lab.figcraft", "pages": ["Screens", "Foundations"], "nav": [["Storage", "tv"]]}))
    (project / "specs" / "home.json").write_text(json.dumps(
        {"name": "Home", "page": "Screens", "bottom": [{"t": "bottomnav", "sel": "Storage"}]}))
    env = dict(os.environ, FIGCRAFT_PROJECT=str(project))
    for step in (["check"], ["dryrun"], ["audit", "--queue"], ["audit", "--check"]):
        run = subprocess.run([sys.executable, BUILD, *step], capture_output=True, text=True, env=env)
        assert run.returncode == 0, run.stdout + run.stderr
    assert "home.json\tmissing" in (project / "rebuild-queue.txt").read_text()


def _full_build(b, tmp_path, monkeypatch, saved_stamp=None):
    """`all --save` of one frame against simulated FigCraft; it saves that frame with saved_stamp."""
    path = b.spec_paths()[0]
    with open(path) as f:
        spec = json.load(f)
    spec.pop("links", None)
    one = tmp_path / os.path.basename(path)
    one.write_text(json.dumps(spec))
    with open(os.path.join(os.path.dirname(BUILD), "fc_commands.json")) as f:
        dry = b.DryTransport(json.load(f))

    def raw(method, params=None, timeout_ms=None):
        if params["command"] == "file.saveAs":
            nodes = [{"id": 1, "name": spec.get("page", b.PAGES[0]), "children": [2]},
                     {"id": 2, "name": spec["name"], "pluginData": {b.STAMP_KEY: saved_stamp or b.spec_stamp(spec)}}]
            with zipfile.ZipFile(params["params"]["path"], "w") as z:
                z.writestr("document.json", json.dumps({"pages": [1], "nodes": nodes}))
            return {}
        return dry(method, params, timeout_ms)

    old_ids = tmp_path / "frames.json"
    old_ids.write_text(json.dumps({spec["name"]: "Dry:1"}))
    for name, value in {"raw": raw, "REG": str(old_ids), "spec_paths": lambda: [str(one)],
                        "CANONICAL": str(tmp_path / "t.figcraft"), "QUEUE": str(tmp_path / "queue.txt")}.items():
        monkeypatch.setattr(b, name, value)
    return b.build_all(None, save=True), [command for command, _ in dry.calls]


def test_a_full_build_forgets_the_frame_ids_of_the_last_one(tmp_path, monkeypatch):
    failed, commands = _full_build(_build(), tmp_path, monkeypatch)
    assert failed == 0
    assert "edit.delete" not in commands


def test_a_full_build_fails_when_the_saved_file_lacks_a_frame(tmp_path, monkeypatch):
    failed, _ = _full_build(_build(), tmp_path, monkeypatch, saved_stamp="0" * 16)
    assert failed == 1


def test_a_spacing_name_is_a_height():
    """FigCraft takes a number there, and the offline check must stop a name that is not one."""
    b = _build()
    assert b.size_props({"h": "s8", "w": "fill"}, "v") == {"height": 8, "sizingV": "fixed", "sizingH": "fill"}
    with pytest.raises(ValueError, match="s9"):
        b.size_props({"h": "s9"}, "v")
