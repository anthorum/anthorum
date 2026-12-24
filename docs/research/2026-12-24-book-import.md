# Books and PDFs as pages: what exists and what we built (2026-12-24)

Task ID.48: an e-book or a PDF becomes notes that reflow. Read from each project's public page or source; no code was copied.

| Tool | Licence | Reads | Makes | Note |
|---|---|---|---|---|
| [obsidian-epub-importer](https://github.com/aoout/obsidian-epub-importer) | not checked | EPUB | a Markdown note per chapter and a contents page | nearest to what we want; no Kindle, FB2 or PDF |
| [marker](https://github.com/datalab-to/marker) | code Apache-2.0 when read | PDF, EPUB and more | Markdown | the best with formulas and hard pages, but it runs models: too heavy for a phone |
| [pymupdf4llm](https://github.com/pymupdf/pymupdf4llm) | AGPL-3.0 or paid | PDF | Markdown | headings from letter sizes, tables, columns |
| [anydoc](https://github.com/firecrawl/anydoc) | MIT | office files, PDF, EPUB | Markdown | a server-side library |
| [KindleUnpack](https://github.com/kevinhendricks/KindleUnpack) | GPL-3.0 | MOBI, AZW3 | the parts of the book | used only to understand the format |

## Taken as ideas

- **A page per chapter and a contents page** (obsidian-epub-importer). Very short chapters stay together and very long ones are cut.
- **Headings from the letters most of the text uses** (pymupdf4llm), but the PDF's own outline and a heading's number (`3.5.2`) win over its size.
- **When unsure, keep a picture** instead of a wrong table.

## Gaps this closes

- Books could only be linked, not read, quoted or searched in the app.
- The PDF reader's Text view shows raw text of one page; converted pages have headings, joined lines, footnotes and tables.
- A book and its highlights (ID.44) share one page, by the same id.

## How it works

`readBook` turns a file into a neutral tree (`BookSource`), `bookPages` writes that as Typst pages. One more format, such as DjVu (ID.49), is one more reader. A PDF goes through `reflowPdf`, which gets letters and their places from the app's PDF engine.

## Left out, and known limits

- Copy-protected books are refused.
- Scanned PDFs have no text; reading them is the job of Digitisation.
- Formulas (MathML) come in as plain text.
- The old MOBI format keeps no indents or code blocks.
- Tables with cells of several lines can lose their header row.
- Tried with 18 e-book files and 6 PDFs, among them free manuals and made-up books, each page compiled with Typst. Kindle files with the denser HUFF packing and files bought from a shop were not tried, nor was a phone.
