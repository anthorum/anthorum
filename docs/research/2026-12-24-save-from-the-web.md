# Saving web pages: tools compared (ID.39)

Date: 2026-12-24. Read from the projects' own pages and packages.

## Clippers

| Tool | How it works | What we took | What we left |
|---|---|---|---|
| [Obsidian Web Clipper](https://github.com/obsidianmd/obsidian-clipper) (MIT) | the add-on reads the article itself, with templates, highlights and an AI step | one press on the page as the browser shows it, so pages behind a sign-in work | templates, variables and highlighting: a second app to look after |
| [MarkDownload](https://github.com/deathau/markdownload) | the add-on makes a Markdown file to download | nothing | a file you still have to import |

Our add-on only hands the page over. The app reads the article, so the phone and the desktop give the same note and there is one reader to keep good.

## Finding the article in a page

Three Dart packages follow Mozilla's Readability, the reader view of Firefox. The first two were run on Mozilla's own 130 test pages and compared with its expected text (overlap of three-word runs, 1 = the same):

| Package | Licence | Size | Overlap | Time for 130 pages |
|---|---|---|---|---|
| [html_readability](https://pub.dev/packages/html_readability) 0.2.1 | MIT | 1,440 lines | 0.960 | 2.2 s |
| [reader_mode](https://pub.dev/packages/reader_mode) 0.2.3 | Apache-2.0 | 6,128 lines | 0.956 | 3.1 s |
| [trafilatura](https://pub.dev/packages/trafilatura) 1.0.1 | Apache-2.0 | 10,462 lines | not run: far more code and ten dependencies | |

Taken: html_readability, and [html2md](https://pub.dev/packages/html2md) (BSD-2-Clause) to turn the article into the Markdown our importer already reads. Both are used as packages; no code was copied. html_readability is new (one author); if it is dropped, reader_mode can take its place in `lib/web_article.dart`.

## Gaps this closes

- The phone kept only the link unless an article worker ran on a computer.
- The desktop had no way to save a page.

## Limits

- A page that builds its text with scripts gives the phone little or nothing; the browser button takes it as shown.
- Character sets read: UTF-8, Latin-1, Windows-1252 and Windows-1251. Others keep the link.
