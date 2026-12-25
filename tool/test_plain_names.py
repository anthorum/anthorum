import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import plain_names as pn  # noqa: E402


def test_kinds_follow_the_task_order():
    assert pn.kind('"$STATUS" == "1"') == "code"
    assert pn.kind('"age", "salary"') == "code"
    assert pn.kind("%text%") == "code"
    assert pn.kind("2023-01-12 Thursday") == "journal_date"
    assert pn.kind("2023_08_24") == "journal_date"
    assert pn.kind("20220812") == "journal_date"
    assert pn.kind("20221399") != "journal_date"
    assert pn.kind("*") == "junk"
    assert pn.kind("email protected") == "junk"
    assert pn.kind("iPad]] [[mini 4") == "damaged"
    assert pn.kind("IADE/Classes/Project I") == "iade_assets"
    assert pn.kind("_assets/pdfs/x.pdf") == "iade_assets"
    assert pn.kind("00 - MOC Design", "00 — MOC Design") == "same_name"
    assert pn.kind("bbc/block4.1", "block4") == "similar"
    assert pn.kind("Casey Reas") == "name_like"
    assert pn.kind("Miranda's Victim") == "name_like"
    assert pn.kind("Вселенная (архипелаг)") != "code"
    assert pn.kind("animated water") == "topic"


def test_code_links_become_literal_brackets():
    text = 'if #tylog.ref-note("\\"$STATUS\\" == \\"1\\"")[ \\"\\$STATUS\\" \\=\\= \\"1\\" ]; then\n- #tylog.ref-note("Real")[Real]\n'
    index = {"notes": [], "problems": [
        {"code": "broken-link", "subject": "notes/a.typ", "message": 'unresolved link: "$STATUS" == "1"'},
        {"code": "broken-link", "subject": "notes/a.typ", "message": "unresolved link: Real"}]}
    plan = pn.plan_literal(index, lambda _: text, ["code"])
    assert [r["new"] for r in plan["repairs"]] == ['\\[\\[ \\"\\$STATUS\\" \\=\\= \\"1\\" \\]\\]']


def test_same_page_map_uses_underscore_titles_and_folded_names_only_when_unique():
    notes = [{"id": "ns", "title": "blender___project___coffemashine.a", "aliases": [], "path": "notes/b.typ"},
             {"id": "moc", "title": "00 — MOC Design", "aliases": [], "path": "notes/m.typ"},
             {"id": "s1", "title": "Sync", "aliases": [], "path": "a.typ"},
             {"id": "s2", "title": "Sync", "aliases": [], "path": "b.typ"}]
    targets = ["blender/project/coffemashine.a", "00 - MOC Design", "sync"]
    index = {"notes": notes, "problems": [
        {"code": "broken-link", "subject": "notes/x.typ", "message": "unresolved link: " + t} for t in targets]}
    text = "".join(f'#tylog.ref-note("{t}")[{t}] ' for t in targets)
    mapping = pn.same_page_map(index, lambda _: text)
    assert mapping == {"blender/project/coffemashine.a": "ns", "00 - MOC Design": "moc"}
    plan = pn.plan_map(index, lambda _: text, mapping)
    assert sorted(r["new"] for r in plan["repairs"]) == [
        '#tylog.ref-note("moc")[00 - MOC Design]', '#tylog.ref-note("ns")[blender/project/coffemashine.a]']


def test_journal_titles_become_date_refs():
    text = '#tylog.ref-note("2023-01-12 Thursday")[2023\\-01\\-12 Thursday] #tylog.ref-note("2023_08_24")[x] #tylog.ref-note("2023-10-1")[y] #tylog.ref-note("Real")[Real]'
    targets = ["2023-01-12 Thursday", "2023_08_24", "2023-10-1", "Real"]
    index = {"notes": [], "problems": [
        {"code": "broken-link", "subject": "daily/a.typ", "message": "unresolved link: " + t} for t in targets]}
    assert [r["new"] for r in pn.plan_dates(index, lambda _: text)["repairs"]] == [
        '#tylog.date-ref("2023-01-12")[2023\\-01\\-12 Thursday]',
        '#tylog.date-ref("2023-08-24")[x]',
        '#tylog.date-ref("2023-10-01")[y]']


def test_plan_pages_skips_a_name_that_folds_equal_to_an_existing_page(tmp_path):
    index = {"notes": [{"id": "x", "title": "Café Zorn", "aliases": [], "path": "notes/e.typ"},
                       {"id": "y", "title": "Other", "aliases": [], "path": "notes/Stem  Only.typ"}]}
    groups = {"person": ["Cafe zorn", "stem only", "Fresh Name"]}
    assert [s["title"] for s in pn.plan_pages(index, groups, str(tmp_path), "20261129-120000")] == ["Fresh Name"]


def test_plan_pages_creates_kinded_pages_that_compile(tmp_path):
    import shutil
    import subprocess
    index = {"notes": [{"id": "x", "title": "Existing Person", "aliases": [], "path": "notes/e.typ"}]}
    groups = {"person": ["Casey Reas", "Ольга Тестова", "Илья Бирман", "Existing Person"], "place": ['Parque "Poets"'],
              "same_as": {"Оля Тестова": "Ольга Тестова"}, "topic": ["React Native"]}
    stubs = pn.plan_pages(index, groups, str(tmp_path), "20261129-120000")
    assert [(s["title"], s["kind"]) for s in stubs] == [
        ("Casey Reas", "person"), ("Ольга Тестова", "person"), ("Илья Бирман", "person"), ('Parque "Poets"', "place")]
    assert len({s["id"] for s in stubs}) == 4 and len({s["path"] for s in stubs}) == 4
    assert 'aliases: ("Оля Тестова",)' in stubs[1]["text"]
    (tmp_path / "notes").mkdir()
    (tmp_path / "_system").mkdir()
    (tmp_path / "_system" / "tylog.typ").write_text("#let note(..args, body) = body\n", encoding="utf-8")
    doc = pn.create_pages(str(tmp_path), stubs, str(tmp_path / "manifest.json"))
    assert len(doc["creates"]) == 4
    if shutil.which("typst"):
        for s in stubs:
            r = subprocess.run(["typst", "compile", "--root", str(tmp_path), str(tmp_path / s["path"]), str(tmp_path / "o.pdf")],
                               capture_output=True, text=True)
            assert r.returncode == 0, r.stderr
    import pytest
    with pytest.raises(FileExistsError):
        pn.create_pages(str(tmp_path), stubs[:1], str(tmp_path / "manifest2.json"))
