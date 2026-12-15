# From Day Log to Thesis: Mixed-Initiative Linking in a Typst-Native Personal Knowledge Base

*Draft extended abstract for CHI 2027 Posters. Deadline 21 January 2027 (AoE). Limit: 4 pages excluding references, ACM single-column submission template, anonymous. Status: draft, 2026-12-15. Fill every `[TODO]` from the writer's own logs; keep personal names out.*

*Anonymity: before submission, replace the product name with "System T", remove the repository link and any self-citation that reveals the authors.*

## Abstract

Researchers capture ideas in daily logs but write in separate tools, so the link between a published sentence and its origin is lost. We present TyLog, an open-source (MIT), local-first personal knowledge base in which every note is a Typst file: readable text, typed records and a typeset document at once. A daily log is the single capture point on phone and desktop. A local language model proposes links from each day's text to existing pages, and nothing is written until the writer decides; every accept and dismiss is stored and reused. Research notes, citekey-named paper pages and thesis chapters live in the same format, so a chapter compiles to a draft or final PDF without export. We report an autoethnographic deployment over [TODO: N] weeks of doctoral work: [TODO: N] link proposals, [TODO: %] accepted, and how acceptance changed as decisions accumulated. We discuss what a decision log adds to personal information management and what a compilable note format costs.

## 1 Introduction

Personal knowledge management (PKM) tools have converged on two designs. File-based tools such as Obsidian and the original Logseq keep Markdown files and add structure through front matter, plugins and queries. Database tools, such as Logseq's 2026 database version, type that structure but move the source of truth into a database and offer Markdown only as a lossy mirror. Writing tools such as Zettlr connect notes to citations and Pandoc export, but are not built for daily capture.

For research work the gap is the path from capture to publication. A remark logged on a phone in October should be traceable from the thesis paragraph it shaped in March. Lab notebook research shows the value of dated, attributable records [Kanza et al. 2017]; Zettelkasten practice shows the value of turning fleeting notes into linked permanent notes [Ahrens 2017; Schmidt 2016]. Few tools keep both properties across the whole path.

We contribute (1) the design of a PKM in which the note, the record and the publication share one compilable format, and (2) a mixed-initiative linking loop whose decisions are stored as data, with (3) early autoethnographic evidence of how such a loop behaves in one researcher's doctoral work.

## 2 Related Work

**Personal information management.** Kidd [1994] argued that knowledge work changes the worker rather than producing stored information, which questions what notes are for. Jones [2007] frames PIM as keeping, finding and re-finding. We treat the daily log as the keeping step and links as the means of re-finding.

**Mixed-initiative interaction.** Horvitz [1999] proposed that automated services should weigh the cost of acting against asking, and let the user stay in control. Amershi et al. [2014] showed that people's feedback to learning systems is noisy and changes over time. Our decision log records exactly that feedback.

**Local-first software.** Kleppmann et al. [2019] set out ideals for software in which users own their data and the network is optional. TyLog follows these with plain files, WebDAV or peer-to-peer sync and local models.

**Typst-based notes.** InkyCap (2026) also stores notes as Typst with typed metadata, on the desktop, and excludes generative AI. TyLog differs in its phone-first capture and its human-decided machine linking.

## 3 System

**Format.** Each note is a `.typ` file that starts with `#show: tylog.note.with(id, kind, title, ...)`. Tasks, references and dates are typed calls (`#tylog.task`, `#tylog.ref-note`, `#tylog.date-ref`). The app indexes these calls; the Typst compiler renders them. Indexes in JSON and SQLite can be deleted and rebuilt from the files.

**Capture.** The app opens on Today. On Android, a voice recorder can be bound to the power button; desktop screenshots are read by OCR on a local machine; AI agents append work summaries to the day's page through a Model Context Protocol server.

**Linking loop.** After the writer pauses, or nightly, a local model reads the day's lines and extracts mentions of people, places, projects and topics. A deterministic resolver maps each mention to existing pages using titles, aliases and past decisions. Confident links are written into a marked block at the end of the day; uncertain ones appear as chips under the note ("name → page?"). The writer accepts, dismisses, or blocks a name–page pair. Each decision is appended to a per-device JSON lines file with time and context, and the resolver consults it on the next run, for example to tell apart two people with the same first name by the projects they co-occur with.

**Research path.** Each bibliography entry has a paper page named by citekey. Highlights made while reading a PDF are saved as marked passages; links can target a page section or passage. A thesis is a Typst project folder; chapter files stay untouched by the app, and a `#draft[...]` block holds notes that render only in the draft build. One command builds the draft or final PDF.

[TODO: Figure 1. The decision strip under a day note, with an accepted link, an uncertain proposal and a new-page suggestion. Use a synthetic day with invented names.]

## 4 Autoethnographic Deployment

**Method.** The first author used the system for [TODO: N] weeks (from [TODO: date]) for doctoral work on [TODO: one neutral line], on an Android phone and desktop machines. We analysed the decision files and the vault's link graph. We report counts only; no note content or names are published.

**Results.** [TODO: Table 1: proposals, accepted, dismissed, blocked, per week.] [TODO: acceptance rate in the first and last two weeks.] [TODO: share of thesis-chapter backlinks whose source is a daily page.] [TODO: time from capture to first link, median.]

**Observations.** [TODO: two or three short observations, for example which mention types were most often dismissed, and whether blocked pairs recurred.]

## 5 Discussion and Limitations

A compilable note format removes the export step between notes and publication, but it costs approachability: a syntax error can stop a preview, and Typst is less known than Markdown. The decision log turns the writer's judgement into data that both improves linking and documents provenance. The evidence is one person's use, by a developer of the system, and cannot show generality. Next, we plan a two-week diary study with 6 to 8 researchers, comparing acceptance curves and interviewing about trust in proposed links.

## References (verify before submission)

- Amershi, S., Cakmak, M., Knox, W. B., Kulesza, T. 2014. Power to the people: the role of humans in interactive machine learning. AI Magazine 35(4).
- Ahrens, S. 2017. How to Take Smart Notes. CreateSpace.
- Horvitz, E. 1999. Principles of mixed-initiative user interfaces. CHI '99. ACM.
- Jones, W. 2007. Keeping Found Things Found. Morgan Kaufmann.
- Kanza, S. et al. 2017. Electronic lab notebooks: can they replace paper? Journal of Cheminformatics 9:31.
- Kidd, A. 1994. The marks are on the knowledge worker. CHI '94. ACM.
- Kleppmann, M., Wiggins, A., van Hardenberg, P., McGranaghan, M. 2019. Local-first software: you own your data, in spite of the cloud. Onward! 2019. ACM.
- Schmidt, J. F. K. 2016. Niklas Luhmann's card index: thinking tool, communication partner, publication machine. In Forgetting Machines. Brill.
- InkyCap. 2026. https://codeberg.org/InkyCap/app
