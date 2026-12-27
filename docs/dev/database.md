# The app's database

Each vault has a SQLite file next to the app's settings. It holds the history of each note, the passages for semantic search, and what waits to be sent. The `.typ` files stay the real notes. There is no copy of the pages for search: word search has its own index, and semantic search reads the pages.

Code: `lib/database/`. `anthorum_database.dart` has the tables (Drift) and the rules, with four parts: `database_open.dart` (which file, damage), `database_passages.dart` (search by meaning), `database_revisions.dart` (what devices tell each other) and `database_imports.dart` (big imports); `note_persistence.dart` saves a note, and `revision_publisher.dart` writes the files other devices read.

## Which file

The first vault that claims it owns `tylog.db` in the app's support folder (`database_owner_vault_id` in `database_metadata`); every other vault has `tylog-<sha256 of the vault id>.db`. The names are kept from before the rename, so an update finds its data. `openDatabaseForVault` picks the file. A vault that has a separate file never claims the shared one, which has no owner again after damage. When a vault is disconnected, a separate file is deleted and the shared one is emptied (`eraseForNewOwner`).

A file that SQLite cannot open because it is damaged or no database is renamed to `<name>.corrupt-<time>` with its side files, and a new empty one is opened, which the index fills. Rows that exist only there (marks not yet moved to their page, unwritten revisions, drafts) stay in the copy. A busy file, a full disk, missing permission or a newer schema leave the file as it is. Damage further inside shows only when a query reads that part: the query fails and leaves a file `<name>-damaged`, and the next open does the same as above.

The connection runs in a background isolate, in WAL mode, with foreign keys on. Always `await db.close()`; do not kill the isolate.

## Tables

| Table | Holds |
|---|---|
| `database_metadata` | Small key and value rows: owner, `note-draft:<revision>`, `note-envelope:<revision>`, `revision-fork:<revision>` |
| `nodes` | Kind, title, text and header as JSON, only for a page with a history, an import record or an edge on this device |
| `edges` | Links between nodes |
| `sources`, `source_versions` | A PDF or note used for passages, and each version of its bytes, extracted or not. A note's `stamp` is the hash of the content its passages were cut from |
| `annotations` | Marks and comments on a source |
| `chunks` | Passages for semantic search with their vector: pending, complete or failed |
| `revisions` | The history: each saved version of a node or an annotation, with its parent |
| `outbox_entries` | Revisions not yet written for other devices |
| `derived_invalidations` | Empty and unused; kept so that older versions open the file |
| `import_jobs`, `import_items` | An import, file by file, so that it can go on after a stop |

## The old copy of the pages

Older versions also kept every page in `nodes` and in a full-text table, `node_search_fts`. `removePageCopy` removes it, once for an open vault and beside the first index pass. It deletes, 500 at a time, the rows of `nodes` that no revision, edge or import record names, empties `derived_invalidations`, drops the table and runs `VACUUM`. The table goes last, so a stopped clean-up goes on at the next start; the `page-copy-space` metadata row does the same for `VACUUM`. When there is no room for `VACUUM`, the file keeps its size. The schema version stays, so an older version opens the file and makes the copy again, and the next start removes it again.

## Rules for revisions

1. A revision never changes, and it is never deleted. Two triggers enforce this. The one exception is a draft: a revision marked `note-draft:` that has no child.
2. Typing makes few revisions. A save within 60 seconds of the draft's first save replaces the draft. Revisions less than 10 minutes apart share one file for other devices.
3. A draft is sealed (its mark goes) before its bytes leave the device, because a failed upload may still have reached somebody.
4. The id of a note's revision is a hash of the node, the parent and the text, so the same save on two devices is one revision.
5. A page that was imported keeps the node id of its import, also when the id in its header changes.

`RevisionPublisher` writes `_system/revisions/<id>.json`, which the ordinary file sync carries. The row leaves the outbox only after the write succeeded. `receiveRevision` answers what happened with an incoming one:

| Answer | Meaning |
|---|---|
| `applied` | It follows this device's newest revision and is now the newest |
| `duplicate` | Already here |
| `conflict` | It has another parent: recorded as a fork, the page is not changed |
| `knownConflict` | A fork that was seen before |
| `missingParent` | Its parent has not arrived yet; try again later |

## Changing the schema

1. Change the table and raise `schemaVersion`. Add a step `if (from < N)` in `onUpgrade` and raise the accepted range there.
2. Put a new index or trigger in a method of its own and call it from both `onCreate` and `onUpgrade`: a new database never runs the upgrade steps.
3. Run `dart run build_runner build` and commit `anthorum_database.g.dart`.
4. Add a test in `test/database/` that opens a database of the old version.

An older app refuses a newer database, so a step is never taken back.
