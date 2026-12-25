# 0009 - Agent memory starts as a verify-first slice

- Status: accepted
- Date: 2026-12-13
- Revised 2026-12-13 after the owner's review (see "Revision" below).
- Citations of notes: see [0013](0013-corrections-reach-every-reader.md) (2026-12-25), they are checked by paragraph.
- Replaces the build order of `docs/plans/2026-12-09-tylog-agent-memo/README.md` (phases AM.A-AM.I). Its principles and research stay.

## Context

The agent memo planned nine phases (Derivation contract, core DB move, sources, Rust tree-sitter extractors, ontology packs, query service, memory mode, atlas views, eval ratchet). None was built. What exists: the repo map (ADR 0004), owned records (`upsert_record`), Incoming proposals (`propose_mention`) and the automatic work log (ADR 0006).

The 2026-12-13 research (`docs/research/2026-12-13-agent-memory-foundation.md`) found:

- Coding-agent memory benchmarks from 2026 (MemDev-Bench, VibeMemBench, DejaVuBench, MemoryArena) show that memory systems often do not beat a memory-off baseline, and can lower success on tasks the agent already solves. The main failure is reusing a memory without checking it still applies. Verified experience did help.
- GitHub Copilot Memory, the only product with a measured gain, stores repo facts with citations to code, checks the cited code before use and expires unused facts after 28 days. Cursor removed its automatic Memories in 2.1 (Nov 2025) in favour of explicit rules.

On 2026-12-13 the owner chose the smaller verify-first slice over keeping the nine phases.

## Decision

1. **A fact is an owned record of kind `fact`** (`notes/records/fact/<id>.typ`, written through `upsert_record`'s path rules). Properties: `statement`, `reason`, `cites` (one or more `owner/name:path` or `owner/name:path#declaration`, plus the map commit at writing time), `source` (work-log note id, PR link or transcript), `status` (`proposed`, `accepted`, `superseded`, `retracted`), `agent`, `recorded_at`, `last_verified`. Files stay the source of truth; nothing new is synced beyond the record page.
2. **Agents propose, the owner accepts.** New facts start as `proposed`. Only `accepted` facts are returned as memory; proposed ones are listed separately so the owner can review them (CLI first, an Incoming card later with its FigCraft frame). A human change always wins over an agent's.
3. **Verify on read.** `recall` checks every citation against the saved repo map for that repository: the file must exist and, when a declaration is cited, a declaration with that name must be in that file. Each fact comes back as `ok`, `changed` (file in the map's last change, declaration moved or the map commit is newer than the fact's) or `broken` (file or declaration gone). A fact not used or verified for 28 days (Copilot's period, a logged starting value) is `stale`. `changed`, `broken` and `stale` facts are returned with that label first, never as plain truth.
4. **Two MCP verbs first.** `remember` proposes a fact. `recall(query, repo?, budget)` returns accepted facts with their verification, then matching notes and work-log entries from `search`, then a repo map overview when `repo` is given, within a character budget. The memo's other verbs (`why`, `neighbours`, `history`, `consolidate`) wait.
5. **Work-log entries keep their process.** `save_conversation` summaries gain the PR link and, where the client gives it, the transcript path, so a fact's `source` can point to the trajectory.
6. **Measure before building more.** 20-30 past tasks from the work log are replayed (Codex on the Mac) in three arms: no memory, repo map only, repo map + accepted facts. Scored: resolved, harm (solved without memory, failed with it), tokens, steps. Cut rules are committed before the run; a null result is reported.
7. **Deferred, not dropped:** the core DB move (memo B), the Rust tree-sitter extractor (D), ontology packs (E), consolidation and bitemporal facts (G), atlas views (H). Each comes back only when the measurement or a real task needs it.

## Consequences

- Agents get a checked memory in one small step, on every platform, with no LLM in the write path.
- The memo's research, security review (reader sets, origin trust) and gates still apply when phase G returns; the fact record keeps `agent` and `source` so those labels can be added later.
- Facts that cite notes, not code, are only checked for existence of the note.
- (Replaced by the revision below, change 2: the map now has a hash per file.) The repo map keeps no per-file content hash, so `changed` is coarse: it can flag a fact whose file changed in a way that does not touch the fact.

## Revision 2026-12-13: decisions, human-signed, checked by content

The owner reviewed the first version (his note "TyLog: проверка памяти проекта", 2026-12-13) and found holes, confirmed in the code:

- An agent could call `upsert_record` with `kind: fact, status: accepted`; "accepted" was a property anyone could write, not a human decision.
- The repo map's change list compares lines, declarations and imports only: `int retries() => 3;` → `0` counted as 0 changed files, so "ok" could hide a changed body.
- Copilot's expiry is 90 days by default (7-180), and reading does not extend it; the first version said 28 days with refresh on read. Age is not a reason to retire a decision.
- The question is "why was this decided, what supports it, does it still apply here?". A code change can break a decision without cancelling it; an episode is evidence, not a rule.

Changes, chosen by the owner the same day:

1. **Acceptance is a human decision row.** `tylog facts accept|retract|supersede` and `tylog facts add` append `{at, fact, decision, hash, by: human}` to `_system/decisions/facts.jsonl`. The hash is sha256 over statement, reason, citations and the cited files' content hashes. A fact counts as accepted only when the latest row accepted that exact content; after any edit it is `edited` and leaves memory until decided again. The record's own `status` property is never read. No MCP tool writes this file, and `upsert_record` refuses `kind: fact`.
2. **Checked by content, not by change lists.** Repo maps carry a 16-hex sha1 per file (`repoMapRules` 3; older maps rebuild on Update), and the change list compares those hashes. A fact stores `cite_shas` beside `cites`. `recall` labels each citation `same` (byte-identical to when it was decided), `changed` (re-check against the code or a test; not revoked), `missing` (file, declaration or note gone) or `unchecked` (no map).
3. **No age-based state.** `stale` and `_system/derived/facts-seen.json` are gone.
4. **`remember` is off for the pilot.** It is not listed, and a call is refused with a pointer to the user. Decisions come from the user (`tylog facts add`) and from the repository's decision records: `recall` with `repo` lists `docs/adr/*` and `docs/decisions/*` titles from the map. Agent proposals return only if the pilot shows they help.
5. **Pilot design (replaces decision 6).** 20-30 past tasks with executable checks, one project (TyLog). Arms: A project instructions only; B + repo map; C + accepted decisions without source checks (run isolated); D + accepted decisions with checks. One fixed candidate set for C and D; same model, budget and checks; no future commits, the final PR, its log entry or any record that answers the task; repeated runs, per-task analysis; stale, irrelevant and still-true decisions included. Stop rules committed first: do not extend if checks do not reduce harm or erase the gain, or manual review does not pay. Measures: resolved, rescued, harmed, input and output tokens, steps, human minutes. A pilot, not proof of effect.
6. **Memo phases A-I stay as options**, not commitments and not cancelled.
7. **Raw dialogs are never stored in synced folders** (`_system/` syncs, including any `private` subfolder); work-log entries keep only links (PR, transcript path).
8. **Scope.** The coding pilot does not test the thesis research question (cost of correct loan and return registration with manual review); it is separate engineering evidence. The novelty claim stays "none documented in the sources read"; no comparative run backs it.

## Revision 2026-12-21: valid time, as-of recall, `remember` as a proposal

ADR 0010 (point 4) lets agents propose memories again; only the user accepts them. The pilot (stage 2) showed no gain from accepted decisions, so this adds no new kind of memory, only time and a way for agents to suggest:

1. **Valid time.** A fact may carry `valid_from` and `valid_until` (`YYYY-MM-DD`, `valid_until` exclusive): when the statement holds in the world. They enter the content hash only when present, so every fact decided before this revision keeps its hash and its decision. Adding or changing a date by hand makes the fact `edited`. `anthorum facts add --from/--until` sets them.
2. **Supersede with a successor.** `anthorum facts supersede <old> --by <new>` writes `replaces: <old>` on the new fact (outside the hash, so it stays accepted), sets the old fact's `valid_until` to today when it had none, and records `superseded` against the old fact's new hash. The old record stays.
3. **As-of recall.** `recall` (MCP `as_of`, CLI `--as-of`) answers for a day D: facts whose latest decision row on or before D accepted them and that are valid on D. Without it D is today and the latest row must accept the exact current text, as before. Facts whose valid time has ended are not memory; recall counts them in one line, `N earlier decisions (ask with as_of)`. With `as_of` the first line names the day, and the labels are marked as checked against the present repo map. The row must have accepted the record's current content (or that content before `supersede --by` set its end), so a record edited since is not shown as decided then. Dates are real calendar days (`2026-02-31` is refused).
4. **`remember` proposes.** MCP `remember` (and `anthorum facts propose`, its shell door) writes a fact record with no decision row: status `proposed`, shown in Incoming like any proposed fact. It never counts as memory until the user accepts it. Guards, in this order: a non-empty `source`; at least one citation; fewer than 20 proposals waiting (else refused, asking the user to review); each citation parses and resolves now (the note exists; the repository is mapped and the file and declaration are in its map); no fact with the same normalised statement and citations, whatever its status (commit pins ignored). `agent` is the MCP client's own name (one line, 60 characters), else `unknown`; it is a label, not an identity.
5. **Still forbidden.** No agent-callable tool writes `_system/decisions/facts.jsonl`; a test calls every listed tool and checks. `upsert_record` still refuses `kind: fact`. Nothing an agent sends can make a fact accepted, edit a record after it is written, or overwrite one (a duplicate is refused; a new record never reuses an existing path). The 20-waiting count is per call, not locked: two server processes racing can pass it together.
