"""site/scripts/roadmap.py: the website shows the plan's and the releases' real state."""
import importlib.util
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "site/scripts/roadmap.py"
spec = importlib.util.spec_from_file_location("site_roadmap", SCRIPT)
site = importlib.util.module_from_spec(spec)
spec.loader.exec_module(site)

CFG = {"show": ["g1"], "hide": ["AR"], "releases": 2, "titles": {"g1": "Sync"}, "texts": {"g1": "It works."}}


def task(tid, text, column="later", tags=("g1",), status="todo", left=""):
    tags = "".join(f'"{t}", ' for t in tags)
    return (f'#tylog.task(\n  id: "{tid}",\n  text: "{text}",\n  status: "{status}",\n  tags: ({tags}),\n'
            f'  properties: (left: "{left}", column: "{column}"),\n)\n')


def release(tag, body, **more):
    return {"tag_name": tag, "body": body, "draft": False, "prerelease": False,
            "published_at": f"2027-01-0{tag[-1]}T10:00:00Z", "html_url": "https://example.org/" + tag} | more


def columns(board, raw=()):
    data = site.build(board, CFG, site.releases(raw), "2027-01-02")
    return {c["name"]: c["cards"] for c in data["columns"]}


def test_a_task_moves_with_the_board():
    for column, name in (("now", "Now"), ("next", "Next")):
        got = columns(task("A.1", "the vault syncs (owner, 1 Jan)", column, left="built; left: a try"))
        assert got[name] == [{"title": "The box syncs", "version": "Built, being tested"}]
    assert columns(task("A.1", "x", "now", status="done"))["Now"] == []


def test_private_goals_and_hidden_sections_stay_off_the_site():
    board = (task("A.1", "thesis", "now", ("g3",)) + task("A.2", "secret", "now", ("g1", "private"))
             + task("AR.1", "article", "now", ()) + task("ID.1", "idea", "now", ("idea",)))
    assert [c["title"] for c in columns(board)["Now"]] == ["Idea"]


def test_a_goal_counts_its_tasks():
    board = task("g1", "G1 old words", tags=("goal",)) + task("A.1", "a") + task("A.2", "b", status="done")
    (goal,) = columns(board)["Later"]
    assert (goal["title"], goal["done"], goal["all"], goal["percent"]) == ("Sync", 1, 2, 50)


def test_only_published_releases_show_and_each_has_its_post():
    raw = [release("v0.1.1", "### Fixed\n\n- One fault. More."), release("mac-1", ""),
           release("v0.1.3", "", draft=True),
           release("v0.1.2", 'In short: a "new" graph {{< x >}}. And more.\n\n### Added\n\n- **Tap** it. Then wait.\n')]
    first, second = columns("", raw)["Shipped"]
    assert (first["title"], first["link"]) == ("Anthorum 0.1.2", "blog/release-0.1.2/")
    assert (second["text"], second["link"]) == ("One fault.", "https://example.org/v0.1.1")
    text = site.post(site.releases(raw)[0])
    assert "- **Tap** it.\n" in text and "{{" not in text and r'description: "A \"new\" graph' in text


def test_the_real_board_has_every_public_goal_with_words():
    cfg = site.tomllib.loads(site.PUBLIC.read_text(encoding="utf-8"))
    ids = {t["id"] for t in site.board_tasks(site.BOARD.read_text(encoding="utf-8"))}
    assert set(cfg["show"]) <= ids & set(cfg["titles"]) & set(cfg["texts"])
