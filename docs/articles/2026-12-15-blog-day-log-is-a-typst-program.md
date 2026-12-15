# Your day log is a Typst program

*Draft for the Typst Forum (Showcase) and a dev blog (dev.to or a personal site). About 1,600 words. Status: draft, 2026-12-15.*

Most note-taking apps ask you to choose: plain text that you own, or structure that the app understands. Markdown gives you the first and bolts on the second with front matter, plugins and query languages. Database apps give you the second and turn the first into an export button.

TyLog takes a third route. Every note is a Typst file. Typst is a modern typesetting language, so the same file is readable text, structured data, and a document that compiles to a typeset PDF. This article explains why that matters most for one kind of work: keeping a daily log that grows into research.

## The problem with logs that never become anything

Researchers, engineers and students keep logs. A lab notebook, a daily note in Logseq or Obsidian, a text file called `notes.txt`. The log is where ideas arrive: a remark from a supervisor, a paper someone mentioned, a failed experiment, the reason a decision was made.

The trouble starts later. The log is fast to write and slow to use. Ideas stay buried in dated pages. When the thesis chapter or the report has to be written, the writer copies text out of the log into a different tool, a word processor or LaTeX, and the link between the sentence and its origin is gone.

Each popular tool handles one half of this well:

- **Logseq** and **Obsidian** make capture easy. The daily page is the default place to write, and links and backlinks connect pages. Publishing a typeset document is left to plugins or exports.
- **Zettlr** is built for academic writing: Markdown, Zotero citations and Pandoc export to whatever format a journal wants. It has no daily log and no phone app.
- **InkyCap**, a new open-source desktop app announced on this forum in June 2026, puts notes in Typst too, with wikilinks, Zotero and PDF/A export. It is desktop-only.

TyLog's goal is the whole chain, on the phone where capture happens and on the desktop where writing happens, without changing format in between.

## What a TyLog note looks like

A note is a `.typ` file with a header:

```typst
#import "/_system/tylog.typ" as tylog
#show: tylog.note.with(id: "2026-12-15", kind: "daily", title: "15 December")

- 09:40 Supervisor: chapter 3 needs a clearer link to provenance work.
  #tylog.ref-note("thesis-ch3")[Chapter 3]
- #tylog.task(id: "t-381", text: "Read the PROV-O primer", due: "2026-12-18")
- Talked to the lab technician about the loan forms. @openlabtwin
```

The app indexes the typed calls (`note`, `task`, `ref-note`, `date-ref`) to build Today, the task list, backlinks and the graph. The Typst compiler renders the same file as a page. No front matter parser, no second source of truth: if the file compiles, the structure is valid.

The JSON and SQLite files TyLog keeps beside the vault are caches. Delete them and the app rebuilds them from the `.typ` files.

## From the log to the chapter

Here is the path a remark takes, using only features that ship today.

1. **Capture.** On Android, a long press on the power button opens the recorder; screenshots are read by OCR on a desktop machine; quick capture writes to today's page. AI agents can log their own work through TyLog's MCP server (`save_conversation`), so a coding session or a literature search leaves a dated entry with what was done and why.
2. **Link.** A local model (Ollama, LM Studio or similar, on your own machine) reads the day's lines and proposes links to existing pages: people, projects, places, papers. Nothing is written until you accept. A dismissed suggestion is remembered, so the same wrong link is not proposed again.
3. **Read.** Each paper in the bibliography gets a page named after its citekey. Reading the PDF in TyLog saves highlights under *Marked passages*; any note that links to the paper appears on its page as *Thoughts elsewhere*. Writing `@key` in a chapter jumps to that page.
4. **Write.** A thesis is an ordinary Typst project folder with `main.typ` and chapters. TyLog treats chapter files as project files and adds nothing to them. A `#draft[...]` block holds a note to yourself inside a chapter.
5. **Publish.** *Build PDF* compiles the whole thesis as *Draft* (draft notes visible, for the supervisor) or *Final* (hidden).
6. **Trace back.** Backlinks on the chapter section lead to the days that mention it, and the link decisions record when and why each connection was made.

At no step does the text leave Typst.

## Why the decisions matter

The interesting part is not that a model suggests links. Many tools do. It is that every suggestion ends in a recorded human decision: accept, dismiss, or "never link this name to this page". Those decisions are stored as plain JSON lines in the vault, per device.

Two things follow. First, the system gets better at your vocabulary without any training run: a first name you confirmed once is linked next time, and who appears with which project tells two people with the same name apart. Second, the log of decisions is itself research data. It shows how much of the machine's work a person accepts, and how that changes over weeks. This is the idea behind mixed-initiative interfaces, described by Eric Horvitz in 1999: the machine proposes, the person decides, and ignoring a proposal is a decision too.

## Sync without a vendor cloud

A daily log only works if it is on the phone. TyLog's release platform is Android, with macOS, Windows and Linux on the desktop. Vaults sync through Nextcloud or any WebDAV server, or directly between two devices over a peer-to-peer tunnel. Uploads count only once the server lists the file again, and anything sync would overwrite is copied to a local undo folder first. Conflicts are shown, not merged silently.

## Honest limits

- No Zotero connector yet. Citations come from a BibTeX file and citekey-named pages. InkyCap and Zettlr are ahead here.
- No block references or query language. If you live in Logseq's outliner, you will miss them.
- No executable plugins. Extensions are data-only packs and folder mounts, by design.
- One developer.

## How it compares

| | TyLog | InkyCap | Logseq | Obsidian | Zettlr |
| --- | --- | --- | --- | --- | --- |
| Note format | Typst | Typst | Markdown, or SQLite in the DB beta | Markdown | Markdown |
| Typeset output | Native | Native, plus Pandoc | No | Plugins | Pandoc |
| Daily log | Centre | Journal | Centre | Core plugin | No |
| Phone app | Android | No | Yes | Yes | No |
| Own sync | WebDAV, P2P | git | Paid | Paid | No |
| Citations | BibTeX, paper pages | Zotero | Zotero (plugin) | Plugins | Zotero |

## Try it

Releases for Android, macOS, Windows and Linux are on GitHub: <https://github.com/berlogabob/TypstSeq/releases>. Logseq and Obsidian vaults can be imported from Settings > Import.

If you use InkyCap or write your thesis in Typst, I would like to hear how you keep your log. A shared convention for Typst note metadata would let both tools read the same vault.

---

**Before publishing:** add a screenshot of the link-decision strip and of a thesis draft PDF; check that the example note compiles against the current `_system/tylog.typ`; decide the licence (the repo has none, so do not call it open source yet); link the Typst Forum InkyCap thread when posting there.
