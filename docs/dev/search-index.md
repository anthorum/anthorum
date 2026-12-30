# Index and search

Three things are built from the notes. All can be deleted; they are made again.

| What | Where | Leaves the device |
|---|---|---|
| Vault index: titles, tags, links, tasks | `_index/index.json` and what the app keeps in memory | no |
| Search index: words per page | `_index/search-index.json.gz` | no |
| Index of one device for the others | `_system/index/<device>.json` | yes, with sync |

A word of the search index is in small letters and without accents (`foldSearch`): `acao` finds "Ação", `еще` finds "ещё" and `иога` finds "Йога". The question is folded the same way. A page is also found by its file name and folder names, but not by its first folder (`notes/`) or a folder that is a number.

Both files in `_index/` hold JSON packed with gzip, `index.json` too although its name does not say so; the reader of `index.json` still accepts an old plain one. Unpack them before you look inside. A search file with an unknown `version` counts as empty, a damaged one is deleted, and both are built again. A file of version 5 or 6 is converted when it is loaded: its words are folded and no page is read again.

## Two version numbers

Both are in `packages/anthorum_core/lib/src/models.dart`.

- `kVaultIndexVersion`: raise it when the Dart code derives something new from the same note. Each note is read again, but not compiled.
- `kVaultQueryVersion`: raise it only when the Typst query changes. Every note is compiled again, which took 14 minutes for 5,000 notes on a phone.

Add a line to the list above the constant that says what changed.

## When a page is read again

The scanner compares size and time first. When they differ it compares the content hash, so a sync that only moves times costs a hash and no compile. `stale` names pages this process has just written: a same-size edit within a second would look unchanged otherwise.

The search index uses the content hash alone. After a new `kVaultIndexVersion` it keeps the words and only takes the titles, tags and aliases again (`derivedStale`). Tasks and attachments are their own search entries, with keys `task:` and `attachment:`.

**A page that can't be read is left out of search without a message.** One bad file must not stop the build. If a page is in the Library but not in Search, check first that its file can be read.

## The index for other devices

Compiling notes is slow on a phone, so a device publishes its result (`packages/anthorum_core/lib/src/index_donor.dart`). Others take an entry only when the content hash is the same. A page with a property outside `donorSafeProperties` is left out completely, because the file goes to a server. An index older than 14 days is not read, and one nobody has renewed for 30 days is deleted.

## Order of results

A result's place depends on what matched, in this order: the id, the whole title, a whole alias, the start of a title, a part of a title, a title with all the words, a part of an alias, then everything else. Inside each group BM25 decides: a rare word counts more than a common one, and a long page does not win only because it is long. `packages/anthorum_core/test/support/search_questions.dart` holds questions with the page that must come first; add a line there for a wrong order. A search also tries the other script (Cyrillic or Latin). With semantic search on, its list and the word list are joined by rank, not by score (`lib/retrieval/hybrid_search.dart`), and names that match the query stay first.

Search and the agents' `search` also show pages with only some of the words (`someWords`), so that a whole question finds its page. They stand after the pages with every word, at most 20, rare words counting most, and a longer word also matches with another ending ("лодка", "лодку"). Beside pages with every word a page must hold at least half of the query. Such a row says "some of the words", and one found only by meaning says "similar meaning": neither is sure. The Library and the page pickers filter, so they keep to every word.

## Search quality

`test/search/search_quality_test.dart` counts how often the right page is among the first, five and ten results. It needs questions with their right pages and a vault of your own, so CI skips it, and it prints counts only. Run it before and after a change of the order:

```
ANTHORUM_QUALITY_DIR=<folder with questions.json and tylog.db, a copy of the app's database> \
ANTHORUM_QUALITY_VAULT=<vault> ANTHORUM_BENCH_DYLIB=<native library> ANTHORUM_BENCH_MODEL_DIR=<model folder> \
flutter test test/search/search_quality_test.dart
```

`questions.json` is a list of `{"q": "...", "kind": "words", "pages": ["notes/a.typ"]}`; `kind` groups the counts, and `none` with no pages is a question the vault can't answer. Keep the folder outside the repository.

Measured on 30 December 2026 with 30 questions, right page in the first five:

| Search | First | In five |
|---|---|---|
| every word (agents before) | 8 | 8 |
| every word and meaning (app before) | 10 | 13 |
| every word, then some of them | 10 | 16 |
| the same and meaning | 11 | 17 |
| the same and pages linked with the best five | 7 to 9 | 17 |
| the same, asked in three other wordings and languages too | 5 | 17 |

So links and more wordings are left out. The likeness in meaning can't say that nothing fits: its best score was 0.85 to 0.88 for questions without an answer and 0.83 to 0.91 for the others. Questions in another language than the page are the weak spot, with 1 of 6 in the first five.

The passages and vectors are in the [database](database.md) (`chunks`). They are cut from the pages themselves: the vault index says which pages there are and which content each has, and only a page with another hash than last time is read (`lib/retrieval/vault_pages.dart`, `note_chunk_sync.dart`). A page that leaves the index loses its passages; without an index nothing is taken away. The model runs on the device (`lib/retrieval/semantic_model.dart` names it).

## Where it runs

`searchNotes` in `lib/workspace_controller.dart` is the one word search of the app: the Search screen and the Library both ask it. It adds pages saved since the last scan (`lib/retrieval/recent_writes.dart`). `@`, `[[` and the page pickers match only names, in the vault index in memory, and rank them with one rule: `NameQuery` in `packages/anthorum_core/lib/src/name_match.dart`. Agents use the same word index (`NoteLookup.search`).

The app scans and searches in a worker isolate (`lib/vault_worker.dart`), which drops the search index from memory after a while without a search. The command line uses the same code through `packages/anthorum_core/lib/src/maintenance.dart`.
