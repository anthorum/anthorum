# Article series from the thesis and the app (2027)

Master copy: the owner's vault (note `20261221-article-series-plan`); this file is the repo copy. Tracker: `docs/plans/activity-plan.md`, section AR.

Status: parked. Owner, 21 Dec 2026 17:19: future task; the focus stays on the current work. The dates in the calendar are the venues' dates, not commitments.

Plan only, nothing is written yet. Owner, 21 Dec 2026: write articles about the thesis and the app, maybe 5 to 7 over time, each with its own focus. A second supervisor will join only if there is output, in good and feasible venues, not weak ones.

## Why a series

One big paper would wait for the whole thesis. A series gives output early, and each article is also one thesis chapter, so no work is done twice. Each article answers one question with one piece of evidence.

Rules for the series:

- Venues are peer-reviewed, indexed, and published by ACM or Springer, or are established journals. No pay-to-publish venues.
- The gap in every article comes from the literature, the way the co-supervisor asked on 17 Dec: field A sees it one way, field B another way, nobody looked at Z.
- No private data. Family notes, student names and numbers stay out. Numbers are shown as totals.
- Use of AI tools in writing and code is disclosed in every article. ACM and Springer ask for this, and an AI tool cannot be an author.

## The seven articles

| **No.** | **Focus and question** | **Venue** | **Deadline** | **Thesis part** |
|---|---|---|---|---|
| A1 | **Who is the author of my knowledge?** The gap and the conceptual model with five rules. Position paper. | ACM Hypertext 2027, 13 to 17 Sep, Limassol, Cyprus. Preprint first. | Call not out. In 2026 it was 27 Mar, moved to 30 Apr. Expect March or April 2027. | Ch. 1 and 4 |
| A2 | **What is known about a person's own archive as agent memory?** Systematic review (PRISMA). | Journal, chosen with the co-supervisor. No fixed date. | Own target: submit in June 2027. | Ch. 3 |
| A3 | **Notes that compile.** Plain Typst files as the one store for notes, records and documents. System paper. | ACM DocEng 2027, 24 to 27 Aug, Calgary, Canada. | Full: abstract 13 Apr, paper 20 Apr 2027. Short: 28 May and 4 Jun 2027. | Ch. 5 |
| A4 | **Claims with proof.** One readable graph format for people and agents, and what it changes for an agent. | K-CAP 2027, 13 to 15 Sep, Pittsburgh, USA. Full 8 pages or short 4 pages. | Not announced. In 2025 abstracts were due 21 Jul. Expect June or July 2027. | Ch. 5 and 6 |
| A5 | **Does a correction reach every agent?** The main experiment: archive, Mem0 and plain files, two devices. | IUI 2028 or CHIIR 2028, or a journal. | Calls not out. Expect October 2027. | Ch. 6 and 7 |
| A6 | **What runs on an ordinary laptop?** Small local models for archive tasks, with and without the app, against 4 to 6 other tools, and our own small model. | EPIA 2027 (Portuguese AI conference, Springer LNAI). | Call not out. In 2026: abstract 15 May, paper 29 May. Expect May 2027. | Ch. 6 |
| A7 | **From paper forms to linked records.** A phone scanner, a local model and a human check on a real paper archive. | TPDL 2027 short paper, or DocEng 2027 short paper. | TPDL call not out, in 2026 it was 18 May. DocEng short: 4 Jun 2027. | Ch. 6, example case |

Dates checked on the web on 21 Dec 2026. "Expect" means the 2027 call is not published and the date is a guess from the last edition. Check again in February.

## What each article needs

### A1 Who is the author of my knowledge?

- **Done:** one-pager v3, chapter 2 (method) and chapter 4 (model, five rules), two literature scoping searches with 36 sources, the gap recheck of 17 Dec.
- **Needs:** the gap written as views of fields (personal knowledge tools, agent memory, data ownership); a table that checks the app against the five rules; one figure of the four layers.
- **First step:** a preprint in January or February, so there is something to show the co-supervisor early. A first preprint on arXiv needs an endorser; the supervisor or the co-supervisor can do it.

### A2 Systematic review

- **Done:** protocol v0.2 (questions, search blocks, 14 validation studies, quality score), Scopus access.
- **Needs:** registration on OSF, the search run, screening with a second screener on 20% of records, data extraction, the concept matrix.
- **Journal:** three candidates to discuss with the co-supervisor: International Journal of Human-Computer Studies, JASIST, Artificial Intelligence Review. Scope and fees are not checked yet.

### A3 Notes that compile

- **Done:** the app (releases 0.38 to 0.45), the Typst package, the comparison with InkyCap, Logseq, Obsidian and Zettlr of 15 Dec, a blog draft.
- **Needs:** measured numbers on two machines (index rebuild, build of a document, vault of about 14 000 notes); a clear statement of what the format costs; figures.
- **If Calgary is not possible:** Hypertext 2027 (technical track) or a software journal.

### A4 Claims with proof

- **Done today (21 Dec):** comparison of 20 graph and memory tools, the format spec and ADR 0010, the code (GF.1 to GF.7). First numbers: `explore` gave 24 of 30 right answers against 11 of 30 for graphify, and 9 against 4 on 12 new questions; call edges match the Dart analyzer at 99.9% precision and 96.0% recall. The memory pilot (144 runs) found no effect of memory on agent tasks, which is a result too.
- **Needs:** a second code base and a second vault; questions written by another person; memory pilot stage 3; text extraction by a local model with the quote check (GF.5, needs the PC).

### A5 Does a correction reach every agent?

- **Done:** the design in chapter 6 (three conditions, 120 tasks, 30 corrections, 10 deletions), the main measure (stale answer rate) and the decision rule. Agent proposals instead of direct writes exist for memory since GF.4b.
- **Needs:** versioned passages, correction propagation, the snapshot tool, the test harness, snapshots on 31 Jan and 31 May 2027, 5 to 10 participants with consent forms.
- **Depends on:** the supervisor's OK on the proposal (owner rule of 16 Dec: build after that approval).

### A6 What runs on an ordinary laptop?

- **Done:** model championship of 16 Dec on the PC (Qwen 4 chosen), our distilled Gemma 4 E2B (recall 72%, precision 69% against its teacher).
- **Needs:** the benchmark plan (own thread, started 21 Dec): tasks, the MacBook and a generic Windows laptop, the same tasks with and without the app, 4 to 6 other tools, local models only.

### A7 From paper forms to linked records

- **Done:** the phone scanner with page detection, form collections, 113 photos of the lab loan archive and 32 PS4 loan forms scanned.
- **Needs:** field extraction on the PC (after 4 Jan), the accuracy table (roadmap goal G6), a note on consent. Names never appear.

## Calendar

| **When** | **What** |
|---|---|
| Jan 2027 | A1 draft and preprint. A2: register the protocol, run the search. |
| Feb to Mar | A3 written and measured. A2 screening. A1 sent to Hypertext when the call opens. |
| 13 and 20 Apr | A3 to DocEng (abstract, then paper). |
| May | A6 to EPIA. A7 to TPDL, or to DocEng short on 4 Jun. |
| Jun | A2 to the journal. |
| Jul | A4 to K-CAP. Thesis handed in (planned). |
| Oct | A5 to IUI 2028 or CHIIR 2028. |

Seven articles beside the thesis is a lot for one person. The smallest set that already counts as output for the co-supervisor is A1, A3 and A2. A4 to A7 follow when their data exists.

## Looked at and left out

- **CHI 2027 posters** (21 Jan 2027, 4 pages, anonymous): a draft from 15 Dec exists, but it was written before the thesis reset, and a poster must be presented in Pittsburgh in May. Open question for the owner.
- **ESWC 2027**: paper deadline was 17 Dec 2026, missed.
- **Knowledge Engineering Review, special issue on memory for LLM agents**: deadline was 15 Dec 2026, missed.
- **JOSS** (software paper): the repo is public since 2 Jul 2026, so the six-month rule is met in January. JOSS also asks for proof of research use and a full AI use statement. Kept in reserve.
- **PaPoC 2027** (sync without a server): last deadline was 30 Jan; too early for the sync redesign. Reserve.
- **UIST 2027** (about 7 Apr) and **CHI 2028 papers**: too hard for a first paper. Not planned.

## Open questions for the owner

Asked one at a time in the thread "Plan articles from the thesis and app".

1. Travel in 2027: Europe only, anywhere if the university pays, or no travel?
1. Which three articles come first? Suggested: A1, A3, A2.
1. CHI poster on 21 Jan: send or skip? Suggested: skip.
1. Authors: owner, the supervisor and the co-supervisor on all, or per article?
1. Language and voice: English, in the owner's own writing voice. Suggested: yes.
