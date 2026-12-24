import helper_name

PAGE = '#import "/_system/tylog.typ" as tylog\n\n#show: tylog.note.with(\n  id: "a-tylog",\n)\n#tylog.task(id: "t")\n'
NEW = PAGE.replace("tylog.typ", "anthorum.typ").replace("as tylog", "as anthorum").replace(
    "tylog.note", "anthorum.note").replace("#tylog.", "#anthorum.")


def test_a_page_keeps_its_name():
    assert helper_name.old_names(NEW) == PAGE
    assert helper_name.like(NEW, PAGE) == NEW
    assert helper_name.like(PAGE, NEW) == PAGE
    assert (helper_name.name_in(NEW), helper_name.name_in(PAGE), helper_name.name_in("")) == ("anthorum", "tylog", "tylog")


def test_the_content_hash_ignores_the_name():
    import enrich_worker

    assert enrich_worker.content_sha(NEW) == enrich_worker.content_sha(PAGE)
    assert enrich_worker.body_lines(NEW) == enrich_worker.body_lines(PAGE)
