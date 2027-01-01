"""The check before a release: features without a command or an agent tool (tool/release_check.py)."""
import json
import re
import urllib.error

import release_check as r

DOORS = """const _missing = 'missing: FAST.35';

final List<Feature> features = [
  _feature('search', noCli: 'anthorum call search runs it', mcp: 'search'),
  _feature(
    'boards',
    noCli: _missing,
    noMcp: _missing,
  ),%s
];

final other = 1;
"""


def test_every_kind_of_reason_is_read():
    text = DOORS % """
  _feature('page rename', cli: 'rename-page', noMcp:
      'by design: a person '
      'does it'),"""
    assert r.gaps(text) == {
        ("search", "command"): "anthorum call search runs it",
        ("boards", "command"): "missing: FAST.35",
        ("boards", "agent tool"): "missing: FAST.35",
        ("page rename", "agent tool"): "by design: a person does it",
    }


def test_a_new_gap_stops_a_release_and_an_old_one_does_not():
    old = DOORS % ""
    assert r.doors(old, old) == ([], ["2 older gaps wait for their task"])
    faults, _ = r.doors(old, DOORS % "\n  _feature('rename', cli: 'rename-page', noMcp: 'missing: AB.1'),")
    assert len(faults) == 1 and "rename: no agent tool yet (missing: AB.1)" in faults[0]


def test_a_new_reason_without_a_task_is_said():
    faults, said = r.doors(DOORS % "", DOORS % "\n  _feature('join', cli: 'join-pages', noMcp: 'by design: x'),")
    assert faults == [] and "join: no agent tool, by design: x" in said


def test_the_real_list_is_read():
    text = (r.ROOT / r.DOORS).read_text(encoding="utf-8")
    assert len({name for name, _ in r.gaps(text)}) > 30


FEATURES = {
    "pages": {"files": ["lib/", "lib/one.dart"], "guides": ["M.md#Pages"], "surfaces": ["x"]},
    "sync": {"files": ["lib/sync/"], "guides": ["M.md#Sync", "docs/sync.md"], "surfaces": ["y"]},
    "graph": {"files": ["lib/graph.dart"], "surfaces": ["z"]},
    "ds": {"files": ["lib/ds/"], "guides": ["M.md#Sync"], "group": "shared"},
}
MANUAL = "# Book\n\n## Pages\n\nOne.\n\n### More\n\nTwo.\n\n## Sync\n\nThree.\n"


def lag(changed, new):
    return r.lagging(FEATURES, changed, {"M.md": MANUAL}.get, {"M.md": new}.get)


def test_a_feature_that_changed_much_needs_a_word_in_its_guide():
    changed = {"lib/one.dart": 90, "lib/two.dart": 10, "lib/sync/a.dart": 99, "lib/ds/a.dart": 900}
    behind, bare = lag(changed, MANUAL)
    assert [name for name, _ in behind] == ["guide of pages"] and bare == []
    # A word under a heading below counts, a word in another chapter does not.
    assert lag(changed, MANUAL.replace("Two", "2")) == ([], [])
    assert len(lag(changed, MANUAL.replace("Three", "3"))[0]) == 1


def test_a_feature_without_a_guide_is_named():
    assert lag({"lib/graph.dart": 500}, MANUAL) == ([], ["graph"])


def test_waiting_frames_are_counted():
    assert r.frames("# comment\n") == []
    assert "2 frames" in r.frames("# c\na.json\tmissing\nb.json\tstale\n")[0][1]


def test_the_website_and_the_tutorial_show_the_last_version():
    def site(version, tree):
        return lambda url: f"now {version}" if url == r.ROADMAP_PAGE else (
            '{"entries": [{"id": "anthorum-tutorial", "sourceTree": "%s"}]}' % tree)

    assert r.outside("v1.2.3+4", "abc", site("1.2.3", "abc")) == ([], [])
    assert [n for n, _ in r.outside("v1.2.3+4", "abc", site("1.2.2", "old"))[0]] == ["website", "tutorial"]

    def down(url):
        raise OSError("no answer")

    behind, said = r.outside("v1.2.3+4", "abc", down)
    assert behind == [] and len(said) == 2


def test_a_commit_message_lets_one_thing_wait_with_a_reason():
    behind = [("guide of vaults", "x"), ("design file", "y")]
    left, said = r.let_wait(behind, "Title\n\nMay wait: guide of vaults, only moved\nMay wait: design file\n")
    assert left == [("design file", "y")] and said == ["guide of vaults waits: only moved"]


def test_the_guides_of_the_list_have_their_chapter():
    text = (r.ROOT / "USER_MANUAL.md").read_text(encoding="utf-8")
    features = json.loads((r.ROOT / r.FEATURES).read_text(encoding="utf-8"))["features"]
    for name, feature in features.items():
        for guide in feature.get("guides", []):
            path, _, heading = guide.partition("#")
            if path == "USER_MANUAL.md" and heading:
                assert r.chapter(text, heading), f"{name}: no chapter {heading}"


def test_the_agent_skill_names_every_tool():
    skill = (r.ROOT / "skills/anthorum/SKILL.md").read_text(encoding="utf-8")
    tools = re.findall(r"^\| `(\w+)` \|", (r.ROOT / "docs/mcp.md").read_text(encoding="utf-8"), re.M)
    assert len(tools) > 15
    assert [t for t in tools if t not in skill] == []


def test_every_built_in_extension_has_a_page_on_the_website():
    entries = json.loads((r.ROOT / "registry/index.json").read_text(encoding="utf-8"))["entries"]
    pages = {p.stem for p in (r.ROOT / "site/content/extensions").glob("*.md")}
    assert [e["id"] for e in entries if e["kind"] == "builtin" and e["id"] not in pages] == []


def test_a_roadmap_job_that_stopped_is_seen(tmp_path):
    state = tmp_path / "state.json"
    assert r.job(state, 0) == []
    state.write_text("{}")
    ran = state.stat().st_mtime
    assert r.job(state, ran + 3600) == []
    assert "50 hours" in r.job(state, ran + 50 * 3600)[0][1]


def test_an_editor_extension_that_changed_gets_a_new_version(tmp_path, monkeypatch):
    changed = {"editors/vscode": "editors/vscode/server.js\n", "editors/zed": "editors/zed/test/run.sh\n"}
    monkeypatch.setattr(r, "git", lambda *a: changed[a[-1]])
    assert r.raised("v1", lambda at, folder: "0.1.0") == ["editors/vscode"], "a test is not shipped"
    assert r.raised("v1", lambda at, folder: "0.1.0" if at == "v1" else "0.1.1") == []
    assert r.raised("v1", lambda at, folder: None if at == "v1" else "0.1.0") == [], "a new extension"

    for folder, (_, main, files) in r.EXTENSIONS.items():
        (tmp_path / folder).mkdir(parents=True)
        for name in files:
            (tmp_path / folder / name).write_bytes((r.ROOT / folder / name).read_bytes())
        old = r.VERSION.search((tmp_path / folder / main).read_text())[2]
        monkeypatch.setattr(r, "version_at", lambda at, folder, old=old: old)
        monkeypatch.setattr(r, "ROOT", tmp_path)
        r.raise_version(folder)
        monkeypatch.undo()
        new = re.sub(r"\d+$", lambda m: str(int(m[0]) + 1), old)
        for name in files:
            before = (r.ROOT / folder / name).read_text().splitlines()
            after = (tmp_path / folder / name).read_text().splitlines()
            lines = [b for a, b in zip(before, after, strict=True) if a != b]
            assert len(lines) == (2 if name == "package-lock.json" else 1) and all(new in x for x in lines), name


def test_a_store_with_an_older_extension_stops_a_release():
    def store(vscode, zed):
        return lambda url: json.dumps({"version": vscode}) if "vsx" in url else (
            f'[anthorite]\nversion = "9.9.9"\n\n[anthorum-lsp]\nsubmodule = "x"\nversion = "{zed}"\n')

    def version(at, folder):
        return "0.1.0" if at == "v1" else "0.1.1"

    assert r.in_stores("v1", version, store("0.1.0", "0.1.1")) == ([], [])
    assert [n for n, _ in r.in_stores("v1", version, store("0.0.9", "0.0.9"))[0]] == ["VS Code extension", "Zed extension"]

    def nowhere(url):
        if "vsx" in url:
            raise urllib.error.HTTPError(url, 404, "Not Found", {}, None)
        return '[anthorite]\nversion = "9.9.9"\n'

    behind, said = r.in_stores("v1", version, nowhere)
    assert behind == [] and [x.split(":")[1] for x in said] == [" in no store yet (LSP.21)"] * 2


def test_a_version_too_soon_after_the_last_is_said_when_checks_wait():
    day = 86400
    assert r.too_soon(0, 5 * day, ["A.1"]) == []
    assert r.too_soon(0, day, []) == []
    line = r.too_soon(0, day, ["A.1", "B.2"])[0]
    assert "1.0 days old" in line and "2 built tasks wait" in line and "A.1, B.2" in line
