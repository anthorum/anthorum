# Handoff 2026-12-09: thesis proposal reframed around the natural-language layer; app fixes on w64-diagrams

State: branch w64-diagrams, app commits 4ff35ba8..4326ad36 (unreleased; installed on this Mac only, /Applications/TyLog.app). Thesis repo (~/Nextcloud/TyLogVault/projects/thesis, local git, no push) at 8cfff67.

## Open, in order
1. Thesis round 9 questions: preprints in or out of the review; how adapter size is measured (generality); when to send the proposal to the supervisor. Decisions log: projects/thesis/notes/2026-12-09-proposal-decisions.typ (rounds 1-8).
2. Register proposal/slr-protocol.typ on OSF (public) before any search; validate search strings against the known-paper set first.
3. App work the proposal now depends on: one shared action model replacing the separate write paths (OLT bridge run by hand, GitHub create issue + board move); calendar write; update/comment/delete actions. Gap doc: docs/plans/2026-12-04-findings-natural-capture.md.
4. Assignment 1 PDF is 877 words but 4 pages; check whether the brief limits pages.

## Decisions this session
- Thesis core = natural-language layer with human review over existing systems: OpenLabTwin store, GitHub issues, calendar; full action set; generality-first main question.
- Smart agriculture stays as application area (user's own grant theme, not supervisor's request).
- Local models compared (championship), best one distilled into a small model; train/test split by period.
- A-B-A periods (3+3+1 weeks); one second person screens 20% of papers and annotates 20% of reports; students' OLT data as counts only.
- Full systematic review (PRISMA-P/2020/-S, 5 sources, 2 strands, guide's 7 quality criteria).

## Gotchas
- Prepared literature materials were informal searches (Oct 2026), not a run SLR; most of references.bib serves the old agri-IoT topic.
- flutter_svg refuses SVGs with >1000 <use> expansions; Typst SVG hits it on long pages (fixed by inlining glyphs in typst_view.dart).
