"""The big made-up vault of tool/persona_audit/make_vault.py."""
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "persona_audit"))
import make_vault  # noqa: E402


def test_the_same_scale_gives_the_same_vault(tmp_path, monkeypatch):
    monkeypatch.setattr(make_vault, "picture", lambda path, lines, colour: (
        path.parent.mkdir(parents=True, exist_ok=True), path.write_bytes(b"x")))
    trees = []
    for name in ("a", "b"):
        make_vault.build(tmp_path / name, 0.05)
        trees.append({str(f.relative_to(tmp_path / name)): f.read_bytes() for f in (tmp_path / name).rglob("*") if f.is_file()})
    assert trees[0] == trees[1]
    assert ".made-up" in trees[0]
    assert "notes/lena-moreau.typ" in trees[0]  # the journeys' notes are still there
    ids = [line for text in trees[0].items() if text[0].endswith(".typ") for line in text[1].decode().splitlines() if line.startswith("  id: ")]
    assert len(ids) == len(set(ids))
    scans = {name.split("/")[3]: json.loads(text) for name, text in trees[0].items() if name.endswith("/scan.json")}
    assert {scan["status"] for scan in scans.values()} == {"new", "read", "reviewed", "sent"}
    for id, scan in scans.items():  # the archive's picture, its note and its record belong together
        assert f"assets/scans/{scan['collection']}/{id}/page.jpg" in trees[0]
        assert f"scans/{scan['collection']}/{id}.typ" in trees[0]
