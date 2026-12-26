import json

import audio_v2 as v2

REPLY = json.dumps({
    "summary": "Resumo.", "scenes": [], "glossary": [], "references": [],
    "title": "  Conversa sobre o ensaio de Medeia  ",
    "tags": ["Teatro", " ensaio ", "teatro", "", 5],
})


def test_schema_asks_for_title_and_tags():
    system = v2.context_messages("", "ru", [(1, "Olá.")])[0]["content"]
    assert '"title": string' in system
    assert '"tags": [string]' in system
    assert "at most 8 words" in system


def test_reply_title_and_tags_are_cleaned():
    result = v2.parse_context_reply(REPLY, {1}, "ru")
    assert result["title"] == "Conversa sobre o ensaio de Medeia"
    assert result["tags"] == ["teatro", "ensaio"]


def test_missing_title_and_tags_are_empty():
    reply = json.dumps({"summary": "S.", "scenes": [], "glossary": [], "references": []})
    result = v2.parse_context_reply(reply, {1}, "ru")
    assert result["title"] == ""
    assert result["tags"] == []


def test_a_title_over_eight_words_is_dropped():
    reply = json.dumps({"summary": "S.", "title": "um dois tres quatro cinco seis sete oito nove", "tags": []})
    assert v2.parse_context_reply(reply, {1}, "ru")["title"] == ""


def test_multi_window_pass_keeps_the_first_title_and_merged_tags(monkeypatch):
    monkeypatch.setattr(v2, "CONTEXT_WINDOW", 1)
    second = REPLY.replace("Conversa sobre o ensaio de Medeia", "Outra").replace('"Teatro"', '"cena"')
    replies = iter([REPLY, second, json.dumps({"summary": "Tudo."})])
    speech = [{"start": 0.0, "kind": "speech", "text": "a"}, {"start": 1.0, "kind": "speech", "text": "b"}]
    result = v2.context_pass(speech, "", "ru", lambda _: next(replies))
    assert result["title"] == "Conversa sobre o ensaio de Medeia"
    assert result["tags"] == ["teatro", "ensaio", "cena"]
