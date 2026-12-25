"""The saved FigCraft file and design/figcraft/rebuild-queue.txt agree (build.py audit --check)."""
import importlib.util
import json
import os
import subprocess
import sys
import zipfile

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
