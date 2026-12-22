# Thesis P1: papers and highlights in the vault — implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The thesis folder lives in the vault as `projects/thesis/`. The app leaves its files alone. Each of the 105 references has a paper page, and highlights made in the PDF reader land on that page as linkable Typst lines.

**Architecture:**
- One primitive, the *Typst project*: a config file plus a scanner branch. It marks headerless `.typ` files under a project root as project files. The app checks `NoteRef.isProjectFile` to keep its fixes and insertions out of them.
- Highlights are `#tylog.passage(...)` calls on paper pages. They are written through `workspace.mutateNote`, read back by a pure-Dart parser, and re-anchored in the PDF by quote plus prefix/suffix.

**Tech Stack:**
- Dart: `packages/tylog_core`, pure, tested with `dart test`.
- Flutter app: `lib/`, tested with `flutter test`.
- Typst helper package: `typst/tylog`.
- pdfrx reader.

**Spec:** `docs/superpowers/specs/2026-11-28-thesis-in-vault-design.md` (P1 sections).

## Global Constraints

- **Who implements what:**
  - codex for edits to existing files and for all tests: `codex exec -m gpt-6-luna -c model_reasoning_effort=medium -s workspace-write -C ~/Documents/GitHub/TypstSeq "<task>" < /dev/null`. If luna fails a task twice, use `gpt-6-terra` (confirm the model name first).
  - Ornith 35b via `~/.claude/skills/pi-delegate/scripts/pi-run.sh` writes only new small implementation files. Use `PI_TOOLS=read,edit,ls,grep` whenever the file already exists. Ornith never writes tests. Ignore pi's rc=0.
  - Claude runs every gate and reads every diff.
- **Gates for every task:** `dart test` (core) or `flutter test <file>` (app), `flutter analyze`, `dart format --set-exit-if-changed` on the touched files.
- **Tests:**
  - Each new test must fail before its fix.
  - Typst writers are tested by compiling with the `typst` CLI: copy `typst/tylog/lib.typ` to `<tmp>/_system/tylog.typ`, then run `typst compile --root <tmp>`. This is the pattern in `test/audio_note_actions_test.dart:103-115`.
- **Real vault:**
  - Never touch `~/Nextcloud/TyLogVault` from tests or tools, except in Tasks 12–13 and only after the user's go-ahead.
  - Backups go to `~/.tylog/backups/`; staging goes to `~/.tylog/staging/`.
- **Devices:**
  - On the P30 use only `org.tylog.tylog.profiletest`.
  - No `flutter drive`, no `svc power stayon`.
  - Install over USB with `adb install -r`. Never through Nextcloud.
- **Do not touch** `tool/vault_junk_articles.py` (an uncommitted change of the user's).
- **Naming:** the helper is `passage`, not `highlight`. Typst has a built-in `highlight`, and the editor already inserts `#highlight[...]`.
- **Copy:**
  - The paper page sections are `= My thoughts` and `= Marked passages`.
  - The linked-references title on paper pages is `Thoughts elsewhere`.
  - The guard snack reads `In a chapter, cite papers with @. Link from your note to the chapter instead.`

## Review Focus

- A quote containing `"`, `\`, `#`, `$`, `*`, `_`, `@` or `<` must serialize to Typst that compiles and parses back to the same string. Covered by Task 5.
- A quote with a line break or a hyphen at a line end, which is common in two-column extraction, must survive the round trip and still re-anchor. Covered by Tasks 5 and 7.
- A paper page with no `= Marked passages` section, because the user renamed or deleted it: appending adds the section at the end and never drops the passage. Covered by Task 5.
- A missing or malformed `typst-projects.json`: the scanner behaves exactly as today, with no crash. Covered by Tasks 2 and 3.
- BibTeX titles with braces or LaTeX accents (`{\'e}`, `{GPS}`): the page title is readable and the page compiles. Covered by Task 6.

---

### Task 1: Sync skips `.git`, `.rag`, `build`

**Files:**
- Modify: `packages/tylog_core/lib/sync_paths.dart:7-13`
- Test: `packages/tylog_core/test/sync_paths_test.dart`

**Interfaces:**
- Produces: `isSyncableVaultPath(path)` returns false when any `/`-segment equals `.git`, `.rag` or `build`.
- Implementer: codex.

- [x] **Step 1: Write the failing test** `sync skips git, rag and build folders`:
  - `isSyncableVaultPath('projects/thesis/.git/HEAD')` is false.
  - `isSyncableVaultPath('projects/thesis/materials/sources/IADE-dissertation-guide/.git/config')` is false.
  - `isSyncableVaultPath('projects/thesis/.rag/index.json')` is false.
  - `isSyncableVaultPath('projects/thesis/build/thesis.pdf')` is false.
  - `isSyncableVaultPath('projects/thesis/thesis/main.typ')` is true.
  - `isSyncableVaultPath('projects/thesis/.gitignore')` is true.
  - `isSyncableVaultPath('notes/builder.typ')` is true.
- [x] **Step 2: Run it.** `cd packages/tylog_core && dart test test/sync_paths_test.dart` should fail on the first expectation.
- [x] **Step 3: Implement** by adding `'.git', '.rag', 'build'` to the segment list.
- [x] **Step 4: Run it again.** `dart test test/sync_paths_test.dart` should pass. Then run the whole core suite with `dart test`: it should pass.
- [x] **Step 5: Commit** with `git commit -m "Sync: skip .git, .rag and build folders"`.

The vault has no existing `build`, `.rag` or `.git` folders. This was checked on 2026-11-28.

### Task 2: Typst project config and project-file rules

**Files:**
- Create: `packages/tylog_core/lib/src/typst_projects.dart` (Ornith)
- Modify: `packages/tylog_core/lib/tylog_core.dart` and `packages/tylog_core/lib/scanner.dart` (export it)
- Test: `packages/tylog_core/test/typst_projects_test.dart` (codex)

**Interfaces:**
- **Produces:**
  - `const kTypstProjectsPath = '_system/settings/typst-projects.json';`
  - `class TypstProject { const TypstProject({required this.root, required this.main}); final String root; final String main; }`
    - `root` is vault-relative with no trailing slash, e.g. `projects/thesis`.
    - `main` is relative to `root`, e.g. `thesis/main.typ`.
  - `List<TypstProject> parseTypstProjects(String json)`. It returns `[]` on malformed JSON or a wrong shape, and skips entries with an empty root, an absolute root or `..` in the root.
  - `TypstProject? typstProjectFor(String path, List<TypstProject> projects)`: the project whose `root + '/'` prefixes `path`.
  - `bool hasTylogHeader(String source)`: true when the source contains `#show: tylog.note.with(` (whitespace-tolerant after `show:`).
  - `String projectFileKind(String path, TypstProject project)`: `'chapter'` when the path under the root has a `chapters/` segment, `'typst-file'` otherwise.
  - `String projectFileTitle(String source, String stem)`: the text of the first line matching `^=\s+(.+)$` (level-1 heading only), trimmed, with any trailing `<label>` removed. Falls back to `stem`.

- [x] **Step 1: Write the failing tests:**
  - `parseTypstProjects('[{"root":"projects/thesis","main":"thesis/main.typ"}]')` gives one project with those fields.
  - `parseTypstProjects('{')`, `('{"root":1}')`, `('[{"root":"/abs","main":"m.typ"}]')` and `('[{"root":"projects/../x","main":"m.typ"}]')` each give `[]`.
  - `typstProjectFor('projects/thesis/thesis/main.typ', ps)?.root == 'projects/thesis'`.
  - `typstProjectFor('projects/thesis-old/a.typ', ps) == null`.
  - `hasTylogHeader('#import "/_system/tylog.typ" as tylog\n#show: tylog.note.with(\n  id: "x",')` is true.
  - `hasTylogHeader('= Introduction\n\nText @key.')` is false.
  - `projectFileKind('projects/thesis/thesis/chapters/01-introduction.typ', p) == 'chapter'`.
  - `projectFileKind('projects/thesis/thesis/main.typ', p) == 'typst-file'`.
  - `projectFileTitle('= Introduction <intro>\n\n== Context', '01-introduction') == 'Introduction'`.
  - `projectFileTitle('#import "template.typ": thesis', 'main') == 'main'`.
- [x] **Step 2: Run** `dart test test/typst_projects_test.dart`. Expected: FAIL (file missing).
- [x] **Step 3: Implement** `typst_projects.dart` with Ornith: `PI_VERIFY='cd packages/tylog_core && dart test test/typst_projects_test.dart' pi-run.sh "<task with the interfaces above>"`.
- [x] **Step 4: Run** the test again: PASS. Read the diff.
- [x] **Step 5: Commit** with `git commit -m "Core: Typst project config and project-file rules"`.

### Task 3: Scanner indexes project files without problems

**Files:**
- Modify:
  - `packages/tylog_core/lib/src/scanner.dart`:
    - read the config at the top of `scanVaultStorage` (`:433`);
    - project-file branch right after `source` is decoded (`:697`);
    - the cached branch's problem check (`:688`);
    - the rederive branch (`~:620-648`).
  - `packages/tylog_core/lib/src/models.dart`: `kVaultIndexVersion` 18 → 19 (`:558`), plus the `NoteRef.isProjectFile` getter.
- Test: `packages/tylog_core/test/scanner_project_files_test.dart`

**Interfaces:**
- **Consumes:** everything Task 2 produces.
- **Produces:**
  - `bool get isProjectFile => metadataSource == 'project-file';` on `NoteRef`.
  - Project-file notes have:
    - `id` = the vault path without `.typ`;
    - `title` = `projectFileTitle`;
    - `kind` = `projectFileKind`;
    - `metadataSource: 'project-file'`;
    - `citations` from the same `_citations()` used today.
  - No Typst inspection, no tasks, no problems of any code.
- Implementer: codex. It's a large file, so not Ornith.

- [x] **Step 1: Write the failing tests.** Fixture: `LocalVaultStorage` on a temp dir, following `scanner_daily_date_test.dart`. Files:
  - `_system/settings/typst-projects.json` = `[{"root":"projects/thesis","main":"thesis/main.typ"}]`
  - `projects/thesis/thesis/main.typ` = `#import "template.typ": thesis\n#include "chapters/01-introduction.typ"\n`
  - `projects/thesis/thesis/chapters/01-introduction.typ` = `= Introduction\n\nAs shown by @baddeley2000.\n`
  - `projects/thesis/papers/baddeley2000.typ`: a managed header with kind `"paper"` and id `"20261128-120000-baddeley2000"`

  Tests:
  - `project files are indexed as chapters without problems`:
    - the chapter note has id `projects/thesis/thesis/chapters/01-introduction`, title `Introduction`, kind `chapter`, `isProjectFile` true, and citations `['baddeley2000']`;
    - `main` has kind `typst-file`;
    - `index.problems.where((p) => p.subject.startsWith('projects/thesis/'))` is empty.
  - `paper page inside a project stays a normal note`: kind `paper`, `isProjectFile` false.
  - `rescan with previous index keeps project files clean`: a second `scanVaultStorage(storage, previous: first)` still has no `projects/thesis/` problems, and the same chapter note.
  - `scanner never writes project files`: the chapter file bytes are identical before and after both scans.
  - `without config, headerless project notes behave as before`: delete the config, rescan with `force: true`; the chapter has kind `project` and `isProjectFile` false.
  - `malformed config behaves as no config`: config `{`, same expectations as above.
- [x] **Step 2: Run** `dart test test/scanner_project_files_test.dart`. Expected: FAIL on the first test (kind `project`).
- [x] **Step 3: Implement.**
  - Read `kTypstProjectsPath` once per scan, if it is in the listing, and parse it with `parseTypstProjects`.
  - In the per-file loop, when `typstProjectFor(relative, projects) != null && !hasTylogHeader(source)`, build the note with `_fallbackNote` plus `copyWith` overrides, stamp `contentHash`, call `onProgress`, and `continue`.
  - In the cached branch, skip `_fallbackProblem` when `cached.metadataSource == 'project-file'`.
  - Bump `kVaultIndexVersion`.
  - Add a `shortcut:` comment: a config edit needs a forced rescan; upgrade by hashing the config into the index stamp if users edit it often.
- [x] **Step 4: Run** the new tests, then the whole core suite with `dart test`. Expected: all PASS.
- [x] **Step 5: Commit** with `git commit -m "Scanner: Typst project files indexed as chapters, never flagged"`.

### Task 4: App guards for project files

**Files:**
- Create: `lib/project_file_guard.dart`
- Modify:
  - `lib/app_mobile/knowledge_flow.dart:211` (`_fixProblems`)
  - `lib/app_mobile/magic_flow.dart:39` (`_applyMagic`) and `:365` (`_runMagic`)
- Test: `test/project_file_guard_test.dart`

**Interfaces:**
- **Consumes:** `NoteRef.isProjectFile` (Task 3).
- **Produces:**
  - `bool magicActionAllowedInProjectFile(MagicAction action)`.
    - True only for: `citation, heading, bold, italic, strike, underline, mono, highlight, time`.
    - False for everything else, including `noteLink, project, mention, tag, task, date, attachment, audio`.
  - `List<PkmsProblem> withoutProjectFiles(List<PkmsProblem> problems, VaultIndex? index)`: drops problems whose `subject` note `isProjectFile`.
  - `const kProjectFileLinkHint = 'In a chapter, cite papers with @. Link from your note to the chapter instead.';`
- Implementer: codex.

- [x] **Step 1: Write the failing tests:**
  - `MagicAction.values.where(magicActionAllowedInProjectFile).toSet()` equals exactly the allowed set above.
  - `withoutProjectFiles` with one problem on a project-file note and one on a normal note returns only the normal one.
  - With `index == null`, it returns the list unchanged.
- [x] **Step 2: Run** `flutter test test/project_file_guard_test.dart`. Expected: FAIL (file missing).
- [x] **Step 3: Implement** the file.
  - In `_fixProblems`, apply `withoutProjectFiles` first and return null if nothing is left.
  - In `_runMagic` and `_applyMagic`, when the current note `isProjectFile` and the action is not allowed, call `showSnack(context, kProjectFileLinkHint)` and return.
  - First grep `applyMagic(` and `applyMagicEdit(` and confirm every insert path, including `richController.applyMagic` (`lib/rich_editor/editing_controller.dart:1022`), is reached only through these two methods. If any is not, guard it the same way.
- [x] **Step 4: Run** the test file, then `flutter test test/` for the magic and knowledge suites, then `flutter analyze`. Expected: all PASS, analyze clean.
- [x] **Step 5: Commit** with `git commit -m "Guard: no fixes or tylog insertions in Typst project files"`.

### Task 5: `passage` helper and passage source/parse

**Files:**
- Modify:
  - `typst/tylog/lib.typ`: add `passage` after `attachment` (`:80-89`).
  - `typst/vault/tylog.typ`: `#let passage = package.passage`, marker `// tylog-package: 0.2.0`, and import path `packages/tylog/0.2.0/lib.typ`.
  - `typst/tylog/typst.toml`: version `0.2.0`.
- Create: `packages/tylog_core/lib/src/passages.dart` (Ornith), exported from `tylog_core.dart`.
- Test: `packages/tylog_core/test/passages_test.dart` (codex)

**Interfaces:**
- **Produces, Typst:** `#let passage(id: none, page: none, quote: "", prefix: "", suffix: "", comment: none)`.
  - It emits `#metadata((schema: 1, entity: "passage", id: id, page: page, quote: quote, prefix: prefix, suffix: suffix, comment: comment)) <tylog-passage>`.
  - Then a block: `p. #page` followed by the quote in a `quote` element, and the comment on its own line when not none.
- **Produces, Dart:**
  - `class Passage { const Passage({required this.id, required this.page, required this.quote, this.prefix = '', this.suffix = '', this.comment}); final String id; final int page; final String quote, prefix, suffix; final String? comment; }`. `page` is 1-based.
  - `String passageSource(Passage p)`: one line `#tylog.passage(id: ..., page: N, quote: ..., prefix: ..., suffix: ..., comment: none|"...")`. Every string goes through `typstString` (`packages/tylog_core/lib/src/values.dart:15`).
  - `List<Passage> parsePassages(String source)`: every `tylog.passage` call found by `locateTypstCalls`, with named arguments read by the balanced argument parser that `setTaskFields` uses (`task_mutation.dart:6`). Malformed calls are skipped.
  - `String appendPassage(String source, Passage p)`:
    - inserts `passageSource(p)` as the last line of the `= Marked passages` section (blank lines trimmed, the way `appendComment` does it in `lib/audio/audio_note_doc.dart:167`);
    - adds `\n= Marked passages\n\n` at the end when the section is missing;
    - returns `source` unchanged when a passage with the same `page` and `quote` already exists.
  - `String setPassageComment(String source, String id, String? comment)`: replaces only that call's `comment:` argument.
  - `String newPassageId(String stem, int page, math.Random random)`: `'$stem-p$page-xxx'`, where `xxx` is 3 chars from `[a-z0-9]`.
  - `Passage passageFromSelection({required String pageText, required int start, required int end, required int page, required String id})`:
    - `quote = pageText.substring(start, end)`;
    - `prefix` = up to 32 chars before;
    - `suffix` = up to 32 chars after;
    - `page` is the 1-based page argument as given.

- [x] **Step 1: Write the failing tests:**
  - Round trip: `parsePassages(appendPassage(base, p)).single` equals `p` field-by-field, for a quote of `He said "x" \\ #a $b$ *c* _d_ @e <f>` and a quote `limited-\ncapacity`.
  - Compile check: `base` is a managed paper page (`_noteSource` shape from `lib/vault.dart:574`) plus two appended passages. Compiled with the typst CLI against `typst/tylog/lib.typ` it exits 0. Skip if `typst` is missing, as in `test/audio_note_actions_test.dart:103`.
  - Idempotence: appending the same page and quote twice equals appending once.
  - A missing section is appended at the end, and the original text before it is unchanged.
  - `setPassageComment(src, id, 'why')`, then `parsePassages(...).single.comment == 'why'`, and every other byte outside that call is unchanged.
  - `newPassageId('baddeley2000', 4, Random(1))` matches `^baddeley2000-p4-[a-z0-9]{3}$`.
  - `passageFromSelection(pageText: 'a'*40 + 'QUOTE' + 'b'*40, start: 40, end: 45, page: 3, id: 'x')`: `prefix.length == 32`, `suffix.length == 32`, `quote == 'QUOTE'`, `page == 3`.
- [x] **Step 2: Run** `dart test test/passages_test.dart`. Expected: FAIL (file missing).
- [x] **Step 3: Implement.**
  - codex edits the three Typst files.
  - Ornith writes `passages.dart`: `PI_TOOLS=read,edit,write,ls,grep` (new file), with `PI_VERIFY` set to the test command.
- [x] **Step 4: Run** `dart test test/passages_test.dart test/package_release_machinery_test.dart`, then the full core `dart test`. Expected: PASS. The release test proves toml, marker and import agree.
- [x] **Step 5: Commit** with `git commit -m "Helper 0.2.0: passage blocks for paper highlights"`.

### Task 6: Paper kind and the paper page generator

**Files:**
- Modify:
  - `packages/tylog_core/lib/src/ontology.dart:35-72`: add class `paper`, label `Paper`, `fields: ['citekey', 'doi', 'year', 'authors']`.
  - `lib/bibliography.dart`: `HayagrivaEntry` gains `final String? doi;` and `final String? authors;`, the latter holding the raw author field with braces stripped. Filled only by `parseBibtexBibliography`.
- Create:
  - `tool/thesis_papers.dart`, the CLI (codex)
  - `lib/thesis/paper_pages.dart`, pure functions (Ornith)
- Test:
  - `test/paper_pages_test.dart` (codex)
  - one line in `packages/tylog_core/test/ontology_test.dart`

**Interfaces:**
- **Consumes:** `serializeNoteHeader` / `NoteMetadataDraft` (`header_repair.dart:168`), `typstString`, `parseBibtexBibliography`.
- **Produces:**
  - `String? matchPdf(HayagrivaEntry entry, List<String> pdfNames)`:
    - returns the unique file name that contains the lowercase ASCII-folded first-author surname and the year, and shares at least half of the title's words of 4 or more letters;
    - returns null when there is no match or more than one.
  - `String cleanBibText(String raw)`:
    - strips braces;
    - maps the LaTeX accents `\'e \`e \^e \"o \~n \c{c}` to Unicode;
    - collapses whitespace.
  - `String paperPageSource(HayagrivaEntry entry, {required String id, String? pdfVaultPath})`. The page has:
    - the managed header: kind `paper`, title `cleanBibText(entry.title)`, aliases `[entry.key]`, properties `citekey`, `doi`, `year`, `authors`;
    - then `#tylog.attachment("/<pdfVaultPath>", kind: "file")[PDF]` when the path is non-null;
    - then `= My thoughts\n\n= Marked passages\n`.
  - CLI: `dart run tool/thesis_papers.dart --bib <file> --articles <dir> --out <dir> --vault-articles projects/thesis/articles`.
    - It writes `<out>/<citekey>.typ` for every entry and `<out>/_review.txt`, which lists entries without a PDF and PDFs without an entry.
    - It exits non-zero without writing anything if any target file exists.
    - The id is `YYYYMMDD-HHMMSS-<slug(citekey)>`, with one timestamp per run.

- [x] **Step 1: Write the failing tests:**
  - `matchPdf` on the entry `baddeley2000` (author `Baddeley, Alan`, year 2000, title "The episodic buffer: a new component of working memory?"):
    - with files `['baddeley-2000-episodic-buffer.pdf', 'tulving-1972-episodic.pdf']` it returns the first;
    - with two Baddeley 2000 files that both match, it returns null.
  - `cleanBibText(r"{GPS} in {\'e}vora") == 'GPS in évora'`.
  - `paperPageSource(...)` compiles with the typst CLI (Global Constraints pattern), and `scanNote` on it gives kind `paper` with `properties['citekey'] == 'baddeley2000'`.
  - The ontology test: `kCoreOntology` has a `paper` class.
- [x] **Step 2: Run** `flutter test test/paper_pages_test.dart`. Expected: FAIL.
- [x] **Step 3: Implement.** Ornith writes `paper_pages.dart`; codex does the CLI, the bibliography fields and the ontology.
- [x] **Step 4: Run** the tests, then `dart run tool/thesis_papers.dart --bib "<thesis>/thesis/references.bib" --articles "<thesis>/articles" --out ~/.tylog/staging/papers-dryrun`. Expected: 105 `.typ` files and a `_review.txt`. Run the command once more and expect a non-zero exit, because the files already exist.
- [x] **Step 5: Commit** with `git commit -m "Paper kind and thesis paper page generator"`.

### Task 7: Reader writes passages to the paper page

**Files:**
- Create: `lib/pdf/paper_link.dart` (Ornith)
- Modify:
  - `lib/pdf/annotation_reattach.dart`: add `anchorPassage`.
  - `lib/pdf/pdf_reader_screen.dart`: save, drawer, initial passage.
  - `lib/app_mobile/settings_flow.dart:374` (`_openAttachment`): pass the paper page and its passages.
  - `lib/app_mobile/navigation_flow.dart:79` (`_handleAtomSource`): a `tylog.passage` tap opens the page's PDF at that passage.
- Test:
  - `test/pdf_annotation_reattach_test.dart` (add)
  - `test/paper_link_test.dart`

**Interfaces:**
- **Consumes:** `Passage`, `appendPassage`, `parsePassages`, `setPassageComment`, `newPassageId`, `passageFromSelection` (Task 5); `workspace.mutateNote(path, fn)` (`lib/workspace_controller.dart:1654`); `workspace.createPage` (`:1536`).
- **Produces:**
  - `List<NoteRef> paperPagesForPdf(VaultIndex index, String pdfPath)`: notes of kind `paper` whose `fileRefs` contain `pdfPath`. If one of them has `properties['pdf-primary'] == pdfPath`, only that one is returned.
  - `ReattachedAnnotation anchorPassage({required Passage passage, required List<PdfTextPage> pages})`:
    - first tries the exact quote on `passage.page - 1`;
    - then all pages;
    - with more than one hit, keeps those whose surrounding text ends with `prefix` and starts with `suffix`;
    - exactly one hit gives `exact`, more than one `ambiguous`, none `missing`.
  - `PdfReaderScreen` takes new optional params: `List<Passage> passages`, `Future<bool> Function(Passage)? onSavePassage`, `Future<bool> Function(String id, String? comment)? onCommentPassage`, `void Function(Passage)? onNewNoteFromPassage`, `Passage? initialPassage`.
  - The SQLite save path runs only when `onSavePassage == null`.

- [x] **Step 1: Write the failing tests:**
  - `anchorPassage` cases:
    - a quote on its own page gives `exact` on that page;
    - with the declared page wrong, the quote found on another page gives `exact` there;
    - the same quote on 2 pages with distinct prefixes gives `exact` on the one with the matching prefix;
    - the same quote, prefix and suffix twice gives `ambiguous`;
    - a quote that is absent gives `missing`;
    - a hyphenated quote `limited-\ncapacity` present verbatim gives `exact`.
  - `paperPagesForPdf`:
    - two paper pages attach `projects/thesis/articles/a.pdf`: both returned;
    - after one gets `pdf-primary`, only that one is returned;
    - a non-paper note attaching the PDF is never returned;
    - a ref stored with or without a leading `/` matches either way.
  - A concurrent-append test in `test/conflict_choice_test.dart`, group `passages appended on two devices`:
    - `local = appendPassage(base, p1)` and `remote = appendPassage(base, p2)` give `ConflictShape.diverged`, and `defaultResolution` is null, so the user must choose and nothing is dropped silently;
    - `appendPassage(remote, p1)` against `remote` gives `localSuperset`.
- [x] **Step 2: Run** `flutter test test/pdf_annotation_reattach_test.dart test/paper_link_test.dart test/conflict_choice_test.dart`. Expected: the new tests FAIL. The conflict test only fails to compile until `appendPassage` exists; it is a guard and needs no production change.
- [x] **Step 3: Implement.**
  - **In the reader:** "Save highlight" builds a `Passage` per selected range with `passageFromSelection` (local page text and offsets, page+1, id from `newPassageId(paper stem, page, Random())`) and calls `onSavePassage`. On success it shows a toast with `Comment` and `New note from passage`. The drawer lists `passages` and anchors each with `anchorPassage`.
  - **In `_openAttachment`:**
    - zero paper pages: ask "Create a paper page for this PDF?" and on yes call `createPage(title from file name, kind: 'paper')`, then append the attachment line with `mutateNote`;
    - several pages: ask which one, then write `pdf-primary` with `replaceNoteProperty` (`header_repair.dart:349`);
    - then pass `onSavePassage: (p) => workspace.mutateNote(paper.path, (s) => appendPassage(s, p))`.
  - **"New note from passage"** creates a note whose body is `#tylog.ref-note("<paper id>")[<paper title>, p. N]` followed by the quote in a Typst `#quote[...]`, and opens it.
- [x] **Step 4: Run** the tests, the `pdf_*` suites and `flutter analyze`. Expected: PASS.
- [x] **Step 5: Commit** with `git commit -m "Reader: highlights are saved as passages on the paper page"`.

### Task 8: Text view in the reader

**Files:**
- Create: `lib/pdf/pdf_text_view.dart` (Ornith)
- Modify: `lib/pdf/pdf_reader_screen.dart`: an app-bar toggle `Text` / `PDF`, using the pages already extracted in `_prepare` (`:58-97`).
- Test: `test/pdf_text_view_test.dart` (codex)

**Interfaces:**
- **Consumes:** `PdfTextPage` (`lib/pdf/pdf_extraction.dart:7`), `passageFromSelection`.
- **Produces:** `PdfTextView({required PdfTextPage page, required ValueChanged<({int start, int end})> onSaveSelection})`.
  - It shows a `SelectableText` with the page text at body size and a 16 dp side gutter.
  - A `Save highlight` button is enabled only with a non-collapsed selection and passes local offsets.
  - The reader maps those offsets through `passageFromSelection` and the same `onSavePassage` as Task 7.

- [x] **Step 1: Write the failing widget tests:**
  - It renders the page text.
  - `Save highlight` is disabled with no selection.
  - After setting a selection through the `SelectableText` controller (or `tester.state` + `selectWordAt`), tapping the button calls back with the selection's start and end.
- [x] **Step 2: Run** `flutter test test/pdf_text_view_test.dart`. Expected: FAIL.
- [x] **Step 3: Implement** the widget and the toggle.
- [x] **Step 4: Run** the test and `flutter analyze`. Expected: PASS.
- [x] **Step 5: Commit** with `git commit -m "Reader: text view of the current page for phone reading"`.

### Task 9: Move device highlights onto paper pages

**Files:**
- Create: `lib/pdf/annotation_migration.dart` (Ornith)
- Modify: `lib/pdf/pdf_reader_screen.dart`. On open, when `onSavePassage != null` and the device database has annotations for this PDF, convert them and append each, then snack `Moved N highlights to the paper page`.
- Test: `test/annotation_migration_test.dart` (codex)

**Interfaces:**
- **Consumes:** `AnnotationData` (`lib/database/tylog_database.dart:111`), `Passage`, `appendPassage`.
- **Produces:** `Passage passageFromAnnotation(AnnotationData a, String idStem, math.Random random)`:
  - `page = a.page + 1`;
  - `quote = a.quote`;
  - `prefix` = the up to 32 chars of `a.context` before the first occurrence of `a.quote`;
  - `suffix` = the up to 32 chars after it;
  - empty strings when the quote is not in the context.

- [x] **Step 1: Write the failing tests:**
  - A context `'xxxx before QUOTE after yyyy'` with quote `QUOTE` gives prefix ending `before `, suffix starting ` after`, and page +1.
  - When the quote is not in the context, prefix and suffix are empty.
  - Migrating the same annotation twice through `appendPassage` leaves one passage, which is the idempotence across devices.
- [x] **Step 2: Run** `flutter test test/annotation_migration_test.dart`. Expected: FAIL.
- [x] **Step 3: Implement.**
- [x] **Step 4: Run** the test. Expected: PASS.
- [x] **Step 5: Commit** with `git commit -m "Reader: device highlights move onto the paper page once"`.

### Task 10: Paper page shows "Thoughts elsewhere" first

**Files:**
- Modify:
  - `lib/widgets/linked_references.dart`: optional `String? title`. When it is set, the header reads `'$title (${backlinks.length})'` instead of `'Linked references (...)'` (`:102`).
  - `lib/app_mobile.dart:3001-3019`: for `currentNote.kind == 'paper'`, put the constrained references panel before `Expanded(child: content)`, with `title: 'Thoughts elsewhere'`.
- Test: `test/linked_references_title_test.dart` (codex)
- Implementer: codex.

- [x] **Step 1: Write the failing widget test.** `LinkedReferences(title: 'Thoughts elsewhere', backlinks: [one], ...)` shows `Thoughts elsewhere (1)`. Without a title it shows `Linked references (1)`.
- [x] **Step 2: Run** it. Expected: FAIL.
- [x] **Step 3: Implement.**
- [x] **Step 4: Run** the test and `flutter analyze`. Expected: PASS.
- [x] **Step 5: Commit** with `git commit -m "Paper pages: thoughts elsewhere above the page"`.

### Task 11: Phase build installed before the move (Claude)

Done 2026-11-28 on the Mac and the A24. The P30 was not connected and still runs 0.26.4+183 (no chapter guards there until it is updated). The `org.tylog.indexer` LaunchAgent ran an Oct 9 CLI (index v13) that overwrote the app index every 15 min; rebuilt with `make install-indexer` (old binary in `~/.tylog/backups/tylog-cli-2026-10-09`).

- [x] **Step 1:** Run the full gates: `flutter test`, `cd packages/tylog_core && dart test`, `flutter analyze`. Expected: all PASS. Then run `graphify update .`.
- [x] **Step 2:** Build and install:
  - Mac release build;
  - A24 by USB;
  - P30 as `.profiletest` only, using the gradle command in `docs/dev/devices.md` with `-PtylogProfileSuffix=.profiletest`.

  Record the P30 `org.tylog.tylog` `firstInstallTime` before and after: it must be unchanged.
- [x] **Step 3:** On each device, open the vault and let it index. Expected: no new problems, and the app version shows the new build.

### Task 12: Move the thesis folder (Claude, needs the user's go-ahead)

Done 2026-11-28: PDF text identical, git status unchanged, Nextcloud logged a move; README note committed (5dc5202).

- [x] **Step 1: Baseline.**
  - Run `cd ~/Nextcloud/Notes/"thesis Andrey Dyakov" && typst compile thesis/main.typ ~/.tylog/staging/thesis-before.pdf && pdftotext ~/.tylog/staging/thesis-before.pdf ~/.tylog/staging/thesis-before.txt`.
  - Run `git status --porcelain` and record its output.
- [x] **Step 2: Backup.** `tar czf ~/.tylog/backups/thesis-2026-11-28.tgz -C ~/Nextcloud/Notes "thesis Andrey Dyakov"`, then `tar tzf … | wc -l` to check the file count.
- [x] **Step 3: Ask the user**, then `mv "~/Nextcloud/Notes/thesis Andrey Dyakov" ~/Nextcloud/TyLogVault/projects/thesis`. The Nextcloud desktop client stays running and is not restarted.
- [x] **Step 4: Config.** Write `~/Nextcloud/TyLogVault/_system/settings/typst-projects.json` = `[{"root":"projects/thesis","main":"thesis/main.typ"}]`.
- [x] **Step 5: Verify.**
  - `git -C ~/Nextcloud/TyLogVault/projects/thesis status --porcelain` matches the baseline.
  - Compile again with `pdftotext` to `after.txt`; `diff before.txt after.txt` is empty.
  - Over WebDAV (creds from `~/.tylog-nc.env`, never printed), the `TyLogVault/projects/thesis/articles/` folder lists 72 PDFs, the old path is gone, and the Nextcloud activity shows a move, not 272 MB of uploads.
- [x] **Step 6: README.** Update the path in `projects/thesis/README.md` and commit it in the thesis repo after the user OKs it.

### Task 13: Paper pages into the vault (Claude, needs the user's review)

Done 2026-11-28: 105 pages, 66 with a PDF via the bib `file` field; 6 PDFs have no bib entry (no page made); review list in `~/.tylog/staging/papers-review-2026-11-28.txt`. Index: 105 paper, 8 chapter, 4 typst-file, 0 thesis problems.

- [x] **Step 1:** Run `dart run tool/thesis_papers.dart --bib ~/Nextcloud/TyLogVault/projects/thesis/thesis/references.bib --articles ~/Nextcloud/TyLogVault/projects/thesis/articles --out ~/.tylog/staging/papers-2026-11-28`.
- [x] **Step 2:** Show the user `_review.txt` (entries without a PDF, PDFs without an entry) in a short list, and fix any matches they correct by hand in staging.
- [x] **Step 3:** After their OK, run `mkdir -p ~/Nextcloud/TyLogVault/projects/thesis/papers && cp -n ~/.tylog/staging/papers-2026-11-28/*.typ ~/Nextcloud/TyLogVault/projects/thesis/papers/`, then count: expect 105.
- [x] **Step 4:** On the Mac app, the 105 notes of kind `paper` appear, and opening one shows the attachment, `My thoughts` and `Marked passages`.

### Task 14: Device check (Claude and the user)

Done 2026-11-28 on the A24 (0.26.4+183 plus P1 commits). Found and fixed on the device: PDF chip tap, Paper/Chapter labels, text-view save and page buttons, the Passage saved snack never leaving, the new note opening under the reader with a long title, duplicate passages, and device highlights coming back after deletion. Test passages and the test note were removed afterwards (backup `~/.tylog/staging/test-cleanup-2026-11-28/`).

- [ ] **Step 1:** (Not possible: the A24 vault is app-private and run-as is blocked on release builds; exclusion is covered by the `sync_paths` tests.) On the A24, after sync, check with `adb shell ls` on the vault that `projects/thesis/` is present and that `.git`, `.rag` and `build` are absent.
- [x] **Step 2:** Open a paper page, then `PDF`. Save a highlight in the PDF and one in the text view, add a comment, and tap "New note from passage".
- [x] **Step 3:** On the Mac after sync, the page shows both passages under `Marked passages`. The new note appears under `Thoughts elsewhere`. `typst compile thesis/main.typ` is unchanged.
- [ ] **Step 4:** (Not done on devices; covered by `test/conflict_choice_test.dart`.) Test a concurrent save:
  - Put the A24 in airplane mode and save a passage on paper X.
  - Save a different passage on X on the Mac.
  - Reconnect and sync.
  - Expected: a conflict choice appears with no default. Picking either side, then re-adding the other passage, leaves both passages on the page. If this shows any loss, it becomes a P1 issue before release.
- [x] **Step 5:** Add a line to `docs/plans/activity-plan.md` and `CHANGELOG.md` (Unreleased) for P1, then commit.
