"""Every feed and article here is made up."""
import json
import re
from datetime import datetime, timedelta, timezone

import feeds_worker as feeds
import pytest

NOW = datetime(2026, 12, 24, 12, 0, tzinfo=timezone.utc)
URL = "https://news.example.org/feed.xml"

RSS = """<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:dc="http://purl.org/dc/elements/1.1/"
     xmlns:media="http://search.yahoo.com/mrss/" xmlns:atom="http://www.w3.org/2005/Atom">
<channel><atom:link href="https://news.example.org/feed.xml" rel="self"/>
<title>Example &amp;amp; News</title><link>https://news.example.org/</link>
<item><title>Tea "prices" #1 *up*</title><link>https://news.example.org/tea?a=1&amp;b=2</link>
  <guid isPermaLink="false">tea-1</guid><dc:creator>Ana Exemplo</dc:creator>
  <pubDate>Wed, 23 Dec 2026 10:30:00 +0100</pubDate><media:title>Not this title</media:title>
  <description>Short.</description>
  <content:encoded><![CDATA[<p>Tea is <b>dear</b> &amp; #hot.</p><script>alert(1)</script><p>Line one<br>line two</p>]]></content:encoded></item>
<item><guid>https://news.example.org/second</guid><description>An item with no title</description></item>
<item><title>Nothing to know it by</title></item>
<item><title>Bad link</title><guid isPermaLink="false">bad</guid><link>javascript:alert(1)</link></item>
</channel></rss>"""

ATOM = """<feed xmlns="http://www.w3.org/2005/Atom"><title type="html">Lab &amp;lt;notes&amp;gt;</title>
<link rel="self" href="/atom.xml"/><link href="https://lab.example.org/"/>
<entry><id>urn:x:1</id><title>Sensors</title><link rel="enclosure" href="/a.mp3"/><link rel="alternate" href="/sensors"/>
<updated>2026-12-22T08:00:00Z</updated><author><name>Rui Exemplo</name></author>
<content type="xhtml"><div xmlns="http://www.w3.org/1999/xhtml"><p>First.</p><p>Second.</p></div></content></entry></feed>"""


def _rss(*numbers):
    return ("<rss><channel><title>Many</title>" + "".join(
        f"<item><title>Story {n}</title><link>https://m.example.org/{n}</link>"
        f"<pubDate>{(NOW - timedelta(hours=100 - n)).strftime('%a, %d %b %Y %H:%M:%S +0000')}</pubDate></item>"
        for n in numbers) + "</channel></rss>")


def _server(*answers):
    """Gives the answers in turn, and remembers what was asked."""
    waiting = list(answers)

    def get(url, headers):
        get.asked.append((url, headers))
        answer = waiting.pop(0)
        return answer if isinstance(answer, tuple) else (200, {}, answer.encode())
    get.asked = []
    return get


def _vault(tmp_path, **more):
    vault = tmp_path / "feeds"
    feeds.add(vault, URL, **more)
    return vault


def _run(vault, get=None, notes=None, now=NOW):
    return feeds.run(vault, notes, get=get or _server(), now=now, log=lambda _: None)


def _titles(vault, folder):
    return sorted(feeds._value(f.read_text("utf-8"), "title") for f in (vault / folder).glob("*.typ"))


def _decide(vault, title, action, id="d1"):
    item = next(f.stem for f in (vault / "items").glob("*.typ") if feeds._value(f.read_text("utf-8"), "title") == title)
    (vault / "outbox").mkdir(exist_ok=True)
    with open(vault / "outbox/decisions.jsonl", "a") as file:
        file.write(json.dumps({"schema": 1, "id": id, "item_id": item, "at": "2026-12-24T12:30:00Z", "action": action}) + "\n")
    return item


def _own(tmp_path, helper=None):
    vault = tmp_path / "mine"
    (vault / "notes").mkdir(parents=True)
    if helper:
        (vault / "_system/settings").mkdir(parents=True)
        (vault / "_system/settings/helper.json").write_text(json.dumps({"name": helper}))
    return vault


def test_rss_becomes_records(tmp_path):
    vault = _vault(tmp_path, tags=["tea"])
    assert _run(vault, _server(RSS))["new"] == 3
    assert _titles(vault, "items") == ["An item with no title", "Bad link", 'Tea "prices" #1 *up*']
    link = "https://news.example.org/tea?a=1&b=2"
    text = (vault / "items" / f"item-{feeds._sha(link)}.typ").read_text("utf-8")
    assert 'title: "Tea \\"prices\\" #1 *up*"' in text and 'kind: "feed-item"' in text and 'date: "2026-12-23"' in text
    assert '"owner": "feeds"' in text and '"status": "waiting"' in text and '"author": "Ana Exemplo"' in text
    assert '"published": "2026-12-23T09:30:00Z"' in text and 'tags: ("tea", )' in text
    assert "Tea is dear & \\#hot.\n\nLine one \\\nline two" in text and "alert" not in text
    assert "|Example & News]]" in text
    assert _titles(vault, "entities") == ["Example & News"]
    assert not any("javascript" in f.read_text("utf-8") for f in vault.rglob("*.typ"))


def test_atom_becomes_records():
    parsed = feeds.parse(ATOM.encode(), "https://lab.example.org/atom.xml")
    assert parsed["title"] == "Lab <notes>" and parsed["website"] == "https://lab.example.org/"
    entry, = parsed["entries"]
    assert entry["link"] == "https://lab.example.org/sensors" and entry["author"] == "Rui Exemplo"
    assert entry["published"] == datetime(2026, 12, 22, 8, tzinfo=timezone.utc) and entry["text"] == "First.\n\nSecond."


def test_rss_1_and_other_encodings():
    data = ('<?xml version="1.0" encoding="windows-1251"?><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#" '
            'xmlns="http://purl.org/rss/1.0/"><channel><title>Пример</title></channel>'
            "<item><title>Чай</title><link>https://r.example.org/1</link></item></rdf:RDF>").encode("cp1251")
    parsed = feeds.parse(data, URL)
    assert parsed["title"] == "Пример" and parsed["entries"][0]["title"] == "Чай"


@pytest.mark.parametrize("data", [b"<html><body>Not found</body></html>", b"<p>broken", b"",
                                  b'<!DOCTYPE x [<!ENTITY a "b">]><rss><channel/></rss>'])
def test_what_is_not_a_feed_is_refused(data):
    with pytest.raises(ValueError):
        feeds.parse(data, URL)


def test_next_run_asks_only_when_due_and_adds_only_new_items(tmp_path):
    vault = _vault(tmp_path)
    assert _run(vault, _server((200, {"etag": '"v1"', "last-modified": "yesterday"}, _rss(1, 2).encode())))["new"] == 2
    _run(vault, now=NOW + timedelta(minutes=59))  # not due: the server has no answer to give
    get = _server((304, {}, b""))
    _run(vault, get, now=NOW + timedelta(minutes=61))
    assert get.asked == [(URL, {"If-None-Match": '"v1"', "If-Modified-Since": "yesterday"})]
    assert _run(vault, _server(_rss(1, 2, 3)), now=NOW + timedelta(hours=3))["new"] == 1


def test_a_failing_feed_waits_longer_and_does_not_stop_the_others(tmp_path):
    vault = _vault(tmp_path)
    feeds.add(vault, "https://other.example.org/rss")
    counts = _run(vault, _server((429, {"retry-after": "7200"}, b""), _rss(1)))
    assert counts["failed"] == 1 and counts["new"] == 1
    state = feeds.state_of(vault)["feeds"][URL]
    assert state["error"] == "HTTP 429" and state["next"] == "2026-12-24T14:00:00Z"
    for hours, wait in ((3, 2), (6, 4)):  # the second and third failure
        now = NOW + timedelta(hours=hours)
        _run(vault, _server((500, {}, b""), (304, {}, b"")), now=now)
        assert feeds.state_of(vault)["feeds"][URL]["next"] == feeds._iso(now + timedelta(hours=wait))


def test_a_feed_that_is_gone_is_not_asked_again(tmp_path):
    vault = _vault(tmp_path)
    _run(vault, _server((410, {}, b"")))
    _run(vault, now=NOW + timedelta(days=9))


def test_only_the_newest_items_wait_and_old_ones_go(tmp_path):
    vault = _vault(tmp_path, waiting=2)
    assert _run(vault, _server(_rss(*range(30))))["new"] == feeds.FIRST
    assert _titles(vault, "items") == ["Story 28", "Story 29"] and len(_titles(vault, "older")) == 8
    assert '"status": "older"' in next((vault / "older").glob("*.typ")).read_text("utf-8")
    later = NOW + timedelta(days=31)
    assert _run(vault, _server(_rss(*range(30))), now=later)["new"] == 0  # nor do the ones it left out come later
    assert _titles(vault, "older") == [] and len(_titles(vault, "items")) == 2


@pytest.mark.parametrize("helper", [None, "anthorum"])
def test_accept_copies_the_item_into_own_notes_once(tmp_path, helper):
    vault, mine = _vault(tmp_path, tags=["tea"]), _own(tmp_path, helper)
    (mine / "notes/Tea _prices_ #1 _up_.typ").write_text("mine")
    _run(vault, _server(RSS))
    item = _decide(vault, 'Tea "prices" #1 *up*', "accepted")
    counts = _run(vault, notes=mine)
    assert counts["kept"] == counts["copied"] == 1
    assert not (vault / "items" / f"{item}.typ").exists()
    record = (vault / "older" / f"{item}.typ").read_text("utf-8")
    assert '"status": "kept"' in record and '"decision_id": "d1"' in record and f'"kept_as": "kept-{item[5:21]}"' in record
    assert (mine / "notes/Tea _prices_ #1 _up_.typ").read_text() == "mine"
    page = mine / "notes/Tea _prices_ #1 _up_ 2.typ"
    text = page.read_text("utf-8")
    assert f"#show: {helper or 'tylog'}.note.with(" in text and '"owner"' not in text and 'tags: ("tea", )' in text
    assert '"source": "Example & News"' in text and "Tea is dear" in text and "[Open the original]" in text
    page.unlink()  # the page is the user's: removing it is final, and so is a kept record
    assert _run(vault, notes=mine)["copied"] == 0 and _run(vault, _server((304, {}, b"")), now=NOW + timedelta(days=90))["kept"] == 0
    assert (vault / "older" / f"{item}.typ").exists()


def test_an_accept_waits_for_the_notes_folder_and_a_stopped_run_writes_no_second_page(tmp_path):
    vault, mine = _vault(tmp_path), _own(tmp_path)
    _run(vault, _server(RSS))
    item = _decide(vault, "Bad link", "accepted")
    assert _run(vault)["kept"] == 1
    record = vault / "older" / f"{item}.typ"
    before = record.read_text("utf-8")
    assert _run(vault, notes=mine)["copied"] == 1
    record.write_text(before, "utf-8")
    assert _run(vault, notes=mine)["copied"] == 0 and len(list((mine / "notes").iterdir())) == 1
    assert "kept_as" in record.read_text("utf-8")


def test_reject_is_final_and_the_first_decision_wins(tmp_path):
    vault, mine = _vault(tmp_path), _own(tmp_path)
    _run(vault, _server(RSS))
    _decide(vault, "Bad link", "rejected")
    _decide(vault, "Bad link", "accepted", "d2")
    with open(vault / "outbox/decisions.jsonl", "a") as file:
        file.write('{"schema": 1, "id": "half')
    counts = _run(vault, notes=mine)
    assert counts["dropped"] == 1 and counts["copied"] == 0
    (vault / feeds.STATE).unlink()  # even when the worker forgot what it has seen
    assert _run(vault, _server(RSS))["new"] == 0


def test_only_its_own_folder(tmp_path):
    (tmp_path / "note.typ").write_text("mine")
    with pytest.raises(SystemExit):
        feeds.add(tmp_path, URL)
    with pytest.raises(SystemExit):
        feeds.add(tmp_path / "feeds", "file:///etc/passwd")
    (tmp_path / "bot-vault.json").write_text('{"schema": 1, "bot": "amadora-news"}')
    with pytest.raises(SystemExit):
        _run(tmp_path)


def test_opml_folders_become_tags(tmp_path):
    file = tmp_path / "subs.opml"
    file.write_text('<opml version="2.0"><body><outline text="Lab"><outline text="One" xmlUrl="https://a.example.org/rss"/>'
                    '</outline><outline text="Two" type="rss" xmlUrl="https://b.example.org/rss"/></body></opml>')
    assert feeds.import_opml(tmp_path / "feeds", file) == 2 and feeds.import_opml(tmp_path / "feeds", file) == 0
    assert feeds.config_of(tmp_path / "feeds")["feeds"] == [
        {"url": "https://a.example.org/rss", "name": "One", "tags": ["Lab"]}, {"url": "https://b.example.org/rss", "name": "Two"}]


def test_a_bad_opml_entry_is_named_and_the_others_come(tmp_path, capsys):
    file = tmp_path / "subs.opml"
    file.write_text('<opml version="2.0"><body><outline text="Bad" xmlUrl="http://[broken"/>'
                    '<outline text="Mail" xmlUrl="mailto:a@example.org"/>'
                    '<outline text="Good" xmlUrl="https://b.example.org/rss"/></body></opml>')
    assert feeds.import_opml(tmp_path / "feeds", file) == 1
    said = capsys.readouterr().err
    assert "[broken" in said and "mailto" in said


def test_a_private_address_is_not_printed_or_written_in_a_note(tmp_path):
    vault, said = tmp_path / "feeds", []
    feeds.add(vault, "https://p.example.org/rss?key=hidden")
    feeds.run(vault, get=_server((403, {}, b"")), now=NOW, log=said.append)
    feeds.run(vault, get=_server(_rss(1)), now=NOW + timedelta(days=1), log=said.append)
    assert said and not re.search("hidden", "".join(said) + "".join(f.read_text("utf-8") for f in vault.rglob("*.typ")))


@pytest.mark.parametrize("answer", [(200, {}, b'<?xml version="1.0" encoding="x-none"?><rss/>'),
                                    (200, {"cache-control": "max-age=" + "9" * 400}, _rss().encode())])
def test_an_odd_answer_fails_one_feed_and_not_the_run(tmp_path, answer):
    vault = _vault(tmp_path)
    feeds.add(vault, "https://other.example.org/rss")
    counts = _run(vault, _server(answer, _rss(1)))
    assert counts["failed"] == 1 and counts["new"] == 1


def test_a_clock_that_ran_ahead_does_not_stop_a_feed(tmp_path):
    vault = _vault(tmp_path)
    _run(vault, _server(_rss()), now=NOW + timedelta(days=9000))
    assert _run(vault, _server(_rss(1)))["new"] == 1


def test_a_long_emoji_title_is_kept_and_year_one_is_no_date(tmp_path):
    vault, mine = _vault(tmp_path), _own(tmp_path)
    title = "\U0001F600" * 90
    _run(vault, _server("<rss><channel><item><link>https://m.example.org/1</link>"
                        f"<title>{title}</title><pubDate>0001-01-01T00:00:00Z</pubDate></item></channel></rss>"))
    item, = (vault / "items").glob("*.typ")
    assert 'date: "2026-12-24"' in item.read_text("utf-8")
    feeds.keep(vault, item.stem)
    assert _run(vault, _server(_rss()), mine, NOW + timedelta(hours=2))["copied"] == 1
