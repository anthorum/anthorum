# TyLog vs InkyCap, Logseq, Obsidian and Zettlr (2026-12-15)

Full comparison with sources: Claude Doc https://claude.ai/artifact/KodmwEKLx1R8znukG1uZYw. This file keeps the findings that steer the product and the articles. It updates `docs/audit-pkms-comparison.md` (August 2026), which compared Logseq and Tine.

## Findings

- **InkyCap is the direct competitor.** Typst notes with typed `#note(...)` metadata, Rust/Tauri desktop app, introduced June 2026, LiLiQ-P 1.1 licence, one developer. Has Zotero, PDF/A and PDF/UA, Pandoc conversion, git sync, journal and agenda; no mobile, no generative AI. Sources: [README](https://codeberg.org/InkyCap/app), [v26.10.2](https://github.com/InkyCap-PKM/app/releases/tag/v26.10.2), [forum](https://forum.typst.app/t/pkm-application-based-on-typst-inkycap/9169).
- **Logseq:** file version frozen at 0.10.x; DB version 2.0.4 still beta (4 Dec 2026), iOS in TestFlight. [releases](https://github.com/logseq/logseq/releases)
- **Obsidian:** 1.16.1 early access (9 Dec 2026); CLI since 1.12; Bases; Sync $4/user/month, Publish $8/site/month, app free incl. work use. [pricing](https://obsidian.md/pricing)
- **Zettlr:** 4.8.0 (Sep 2026), GPL, desktop only, Zotero/Pandoc/PDF viewer, no daily log. [4.0](https://www.zettlr.com/post/zettlr-400-released)

## TyLog's position

Only TyLog carries one format from phone capture through linked research notes to a typeset thesis PDF, and only TyLog keeps machine link proposals as recorded human decisions. See the chapter "From day log to research output" in the doc.

## Actions (ranked)

1. Done: MIT licence file at the repo root (the Typst package was already MIT). JOSS still needs six months of public development history.
2. Zotero bridge: read a Better BibTeX auto-exported `.bib` and create paper pages.
3. Contact InkyCap about a shared Typst note-metadata convention or importer.
4. PDF/A export for thesis submission.
5. A small diary study (6 to 8 researchers, 2 weeks) for publishable evidence.

## Articles

- Blog: [articles/2026-12-15-blog-day-log-is-a-typst-program.md](../articles/2026-12-15-blog-day-log-is-a-typst-program.md), for the Typst Forum Showcase and a dev blog.
- CHI 2027 Poster (21 Jan 2027 AoE, 4 pages, anonymous): [articles/2026-12-15-chi27-poster-draft.md](../articles/2026-12-15-chi27-poster-draft.md).
- Later: DocEng 2027 short paper or demo (CFP not out; 2026 short papers were due mid-June), JOSS after the licence.
