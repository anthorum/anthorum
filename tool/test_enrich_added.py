import enrich_worker as enrich

DAY = """#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "2026-12-05",
  title: "2026-12-05",
  kind: "daily",
  date: "2026-12-05",
)

= 2026-12-05

== Reading
- Read: Lisbon news
- Added: GitHub Projects Community
- Added: #tylog.ref-note("md-1")[Forma and Google]

- 09:36 call with André about IADE.
"""


def test_added_lines_are_not_journal_text():
    lines = [line for _, line in enrich.body_lines(DAY)]
    assert lines == ["- 09:36 call with André about IADE."]


def test_line_numbers_still_count_skipped_lines():
    numbered = enrich.body_lines(DAY)
    assert numbered[0][0] == DAY.split("\n").index("- 09:36 call with André about IADE.") + 1
