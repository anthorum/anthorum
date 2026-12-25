"""Everybody here is made up."""
import json

import contact_book as book
import pytest


def _message(number, uid, text, *, name="Ana Exemplo", entities=None, **more):
    return {"id": number, "type": "message", "date": "2026-01-02T10:00:00", "date_unixtime": str(1000 + number),
            "from": name, "from_id": f"user{uid}", "text": text,
            "text_entities": entities or [{"type": "plain", "text": text}], **more}


INTRO = "Всем привет! Меня зовут Ана.\nЯ керамист, живу в Лиссабоне #1 *ура* [да]"


def _export(folder, *messages, chat=77):
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "result.json").write_text(json.dumps(
        {"name": "Test", "type": "private_supergroup", "id": chat, "messages": list(messages)}), "utf-8")
    return folder


def _answer(intro, **more):
    return {"intro": intro, "name": "Ана", "area": ["ремесло", "магия"], "keywords": ["керамика", "Керамика"],
            "looking_for": [], "open_to": ["платная работа"], "city": "Лиссабон", **more}


def _page(vault):
    return next((vault / "notes").glob("*.typ")).read_text("utf-8")


def test_page_keeps_the_words_and_only_supported_answers(tmp_path):
    link = [{"type": "plain", "text": INTRO + " "}, {"type": "text_link", "text": "инстаграм", "href": "https://example.org/ana"}]
    export = _export(tmp_path / "e", _message(1, 5, INTRO, entities=link))
    counts = book.run(export, tmp_path / "v", ask=lambda _: _answer([1]), log=lambda _: None)
    assert counts["added"] == 1
    page = _page(tmp_path / "v")
    assert 'id: "tg-5"' in page and 'title: "Ана"' in page and 'aliases: ("Ana Exemplo", )' in page
    assert '"area": ("ремесло", )' in page and '"keywords": ("керамика", )' in page
    assert "Меня зовут Ана. \\\n" in page and r"\#1 \*ура\* \[да\]" in page
    assert '#link("https://example.org/ana")[инстаграм]' in page
    assert '"intro_link": "https://t.me/c/77/1"' in page
    assert '"publish": "not asked"' in page


def test_name_and_city_nobody_said_are_dropped():
    message = _message(1, 5, "Привет, я рисую комиксы и ищу соавтора")
    person = book.checked(_answer([1], name="Мария", city="Порту"), [message], "Ana Exemplo")
    assert person["name"] == "Ana Exemplo" and person["city"] == ""
    assert book.checked(_answer([]), [message], "x") is None


def test_second_run_adds_only_new_people_and_keeps_edits(tmp_path):
    vault, asked = tmp_path / "v", []

    def ask(messages):
        asked.append(messages[0]["id"])
        return _answer([messages[0]["id"]]) if messages[0]["id"] != 2 else _answer([])

    first = [_message(1, 5, INTRO), _message(2, 6, "Кто знает, где купить глину в городе?")]
    book.run(_export(tmp_path / "e", *first), vault, ask=ask, log=lambda _: None)
    file = next((vault / "notes").glob("*.typ"))
    file.write_text(file.read_text("utf-8") + "\nMy note.\n", "utf-8")
    book.run(_export(tmp_path / "e", *first, _message(3, 7, INTRO, name="Rui")), vault, ask=ask, log=lambda _: None)
    assert asked == [1, 2, 3]
    assert "My note." in file.read_text("utf-8") and len(list((vault / "notes").glob("*.typ"))) == 2


def test_late_introduction_is_found(tmp_path):
    vault, question = tmp_path / "v", _message(2, 6, "Кто знает, где купить глину в городе?")
    book.run(_export(tmp_path / "e", question), vault, ask=lambda _: _answer([]), log=lambda _: None)
    counts = book.run(_export(tmp_path / "e", question, _message(9, 6, INTRO)), vault, ask=lambda _: _answer([9]),
                      log=lambda _: None)
    assert counts["added"] == 1


def test_removed_people_do_not_come_back(tmp_path):
    vault = tmp_path / "v"
    export = _export(tmp_path / "e", _message(1, 5, INTRO), _message(2, 6, INTRO))
    ask = lambda messages: _answer([messages[0]["id"]])  # noqa: E731
    book.run(export, vault, ask=ask, log=lambda _: None)
    assert book.remove(vault, "5")
    book.pages(vault)["6"].unlink()  # deleted in the app
    book.run(export, vault, ask=ask, log=lambda _: None)
    book.run(export, vault, ask=ask, log=lambda _: None)
    assert not book.pages(vault)
    assert json.loads((vault / book.STATE).read_text())["people"] == {"5": {"status": "removed"}, "6": {"status": "removed"}}


def test_photo_from_a_later_export_is_added(tmp_path):
    vault, ask = tmp_path / "v", lambda _: _answer([1])
    book.run(_export(tmp_path / "e", _message(1, 5, INTRO, photo="(File not included.)")), vault, ask=ask, log=lambda _: None)
    assert '"pictures"' not in _page(vault)
    (tmp_path / "e/photos").mkdir()
    (tmp_path / "e/photos/1.jpg").write_bytes(b"jpeg")
    export = _export(tmp_path / "e", _message(1, 5, INTRO, photo="photos/1.jpg"))
    assert book.run(export, vault, ask=ask, log=lambda _: None)["photos"] == 1
    assert '"pictures": "assets/people/' in _page(vault)
    assert book.run(export, vault, ask=ask, log=lambda _: None)["photos"] == 0


def test_refuses_a_folder_with_other_content_and_another_group(tmp_path):
    (tmp_path / "main").mkdir()
    (tmp_path / "main/diary.typ").write_text("x")
    export = _export(tmp_path / "e", _message(1, 5, INTRO))
    with pytest.raises(SystemExit):
        book.run(export, tmp_path / "main", ask=lambda _: _answer([1]), log=lambda _: None)
    book.run(export, tmp_path / "v", ask=lambda _: _answer([1]), log=lambda _: None)
    with pytest.raises(SystemExit):
        book.run(_export(tmp_path / "other", _message(1, 5, INTRO), chat=78), tmp_path / "v", log=lambda _: None)


def test_a_removed_person_leaves_no_photo(tmp_path):
    vault = tmp_path / "v"
    (tmp_path / "e/photos").mkdir(parents=True)
    messages = []
    for number in (1, 2):
        (tmp_path / f"e/photos/{number}.jpg").write_bytes(b"jpeg%d" % number)
        messages.append(_message(number * 1000, number, INTRO, photo=f"photos/{number}.jpg"))
    export = _export(tmp_path / "e", *messages)
    ask = lambda found: _answer([found[0]["id"]])  # noqa: E731
    book.run(export, vault, ask=ask, log=lambda _: None)
    assert len(list((vault / "assets/people").iterdir())) == 2
    book.remove(vault, "1")
    book.pages(vault)["2"].unlink()  # deleted in the app; the next import cleans up
    book.run(export, vault, ask=ask, log=lambda _: None)
    assert not list((vault / "assets/people").iterdir())


def test_an_export_still_being_written_is_skipped(tmp_path):
    _export(tmp_path / "ChatExport_1", _message(1, 5, INTRO))
    (tmp_path / "ChatExport_2").mkdir()
    (tmp_path / "ChatExport_2/result.json").write_text('{"name": "Te')
    assert book.find_export(tmp_path)[1].name == "ChatExport_1"


@pytest.mark.parametrize("text", ["Привет! Я Ана, рисую комиксы для детей", "Всем добрый день\nя — фотограф, снимаю концерты"])
def test_later_introductions_without_the_usual_words(text):
    chatter = [_message(n, 5, "Кто-нибудь идёт сегодня на концерт?") for n in range(1, 9)]
    found = book.candidates([*chatter, _message(20, 5, text), _message(21, 5, "Думаю, я не смогу прийти сегодня вечером")])
    assert [m["id"] for m in found] == [1, 2, 3, 4, 5, 20]


def test_a_place_or_another_member_is_not_their_link_and_keywords_are_reused(tmp_path):
    parts = [{"type": "plain", "text": INTRO + " "}, {"type": "mention", "text": "@rui_exemplo"},
             {"type": "link", "text": "https://maps.app.goo.gl/x"}, {"type": "link", "text": "example.org/ana"}]
    vault = tmp_path / "v"
    book.run(_export(tmp_path / "e", _message(1, 5, INTRO, entities=parts)), vault, ask=lambda _: _answer([1]),
             log=lambda _: None)
    assert '"link": "https://example.org/ana"' in _page(vault)
    assert book.keywords_in(vault) == ["керамика"]


def test_tags_repeat_area_and_keywords_and_older_pages_get_them_once(tmp_path):
    vault = tmp_path / "v"
    book.run(_export(tmp_path / "e", _message(1, 5, INTRO)), vault, log=lambda _: None,
             ask=lambda _: _answer([1], keywords=["керамика", 'глина "белая"', "ремесло"]))
    new = _page(vault)
    full = r'  tags: ("person", "ремесло", "керамика", "глина \"белая\"", ),'
    assert full in new and book.add_tags(vault) == 0
    file = next((vault / "notes").glob("*.typ"))
    file.write_text(new.replace(full, '  tags: ("person", "мой", ),'), "utf-8")
    assert book.add_tags(vault) == 1
    assert _page(vault) == new.replace(full, full.replace('"person", ', '"person", "мой", '))


def test_the_book_shows_each_person_once_and_skips_who_said_no(tmp_path):
    vault = tmp_path / "v"
    export = _export(tmp_path / "e", _message(1, 5, INTRO), _message(2, 6, INTRO, name="Rui \"R\" Exemplo"), _message(3, 7, INTRO, name="Eva Exemplo"))
    book.run(export, vault, log=lambda _: None, ask=lambda found: _answer(
        [found[0]["id"]], name="", area=["музыка", "фото"], looking_for=["барабанщик"]))
    no = book.pages(vault)["7"]
    no.write_text(no.read_text("utf-8").replace('"publish": "not asked"', '"publish": "no"') + "\nMy private note.\n", "utf-8")
    yes = book.pages(vault)["5"]
    yes.write_text(yes.read_text("utf-8") + "\nMy private note.\n", "utf-8")
    yes.write_text(yes.read_text("utf-8").replace('"publish":', '"publish_fields": ("introduction", "area", "keywords", ), "publish":'), "utf-8")
    with pytest.raises(SystemExit, match="Nobody"):
        book.book(vault, "Test")
    source = book.book(vault, "Test", not_asked=True)
    assert source.count("#person(\"p") == 2 and source.count("<p5>") == 3  # music, photo and the keyword list
    assert "Eva" not in source and "private" not in source
    assert '"Rui \\"R\\" Exemplo"' in source and source.count('("Ищет", "барабанщик")') == 1


@pytest.mark.parametrize("said, shown", [('"yes"', 1), ('("yes", )', 1), ('"no"', 0), ('("no", )', 0), ('"maybe"', 0),
                                         ('"not asked"', 0)])
def test_the_book_takes_only_a_yes(tmp_path, said, shown):
    vault = tmp_path / "v"
    book.run(_export(tmp_path / "e", _message(1, 5, INTRO)), vault, log=lambda _: None,
             ask=lambda found: _answer([found[0]["id"]]))
    page = book.pages(vault)["5"]
    page.write_text(page.read_text("utf-8").replace('"publish": "not asked"', f'"publish": {said}'), "utf-8")
    assert len(book.people_of(vault)) == shown


def test_people_with_one_name_are_told_apart(tmp_path):
    vault = tmp_path / "v"
    words = {1: "вокал", 2: "бас-гитара"}
    book.run(_export(tmp_path / "e", _message(1, 5, INTRO), _message(2, 6, INTRO)), vault, log=lambda _: None,
             ask=lambda found: _answer([found[0]["id"]], keywords=[words[found[0]["id"]]]))
    source = book.book(vault, "Test", not_asked=True)
    assert "[Ана] (вокал)" in source and r"[Ана] (бас\-гитара)" in source
