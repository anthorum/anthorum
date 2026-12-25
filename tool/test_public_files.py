"""The check that keeps private things out of the public repository."""
import public_files as p


def test_records_stay_out_of_docs():
    for path in ("docs/plans/2027-01-02-x-handoff.md", "docs/research/new.md", "docs/2027-01-02-report.md",
                 "docs/thesis/status.pdf", "docs/audits/2027-01-02/a.md", "docs/report.pdf"):
        assert p.record(path), path
    for path in ("docs/mcp.md", "docs/adr/0014-x.md", "docs/plans/activity-plan.md", "docs/dev/testing.md", "lib/a.dart"):
        assert not p.record(path), path


def test_real_addresses_are_found_and_made_up_ones_are_not():
    real = "write to someone" + "@" + "gmail.com"
    device = ":".join(["3c", "b0", "ed", "40", "aa", "71"])
    assert [n for n, _ in p.faults("docs/a.md", f"ok\n{real}\n{device}\n")] == [2, 3]
    assert p.faults("a.dart", "ana@example.org mara@x.org 1@fakeiad.pt noreply@anthropic.com git@github.com") == []
    assert p.faults("a.dart", "a digest 3c:b0:ed:40:aa:71:22:10") == []


def test_private_names_are_reported_without_the_name(tmp_path, monkeypatch):
    (tmp_path / "names").write_text("# people\nZed Quill\n")
    monkeypatch.setenv("ANTHORUM_PRIVATE_NAMES", str(tmp_path / "names"))
    found = p.faults("docs/a.md", "met Zed Quill\nZed Quillon is someone else\n", p.private_names())
    assert [n for n, _ in found] == [1] and "Quill" not in found[0][1]
