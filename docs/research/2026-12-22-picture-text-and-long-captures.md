# Text from any picture, and several pictures of one long thing (2026-12-22)

Two linked questions from the owner. A check, not an order to build: ideas ID.9 and ID.10.

1. Can a photo of a receipt on the daily page, with a tag or a project link, be read the way screenshots are?
2. Can 2 or 3 overlapping photos of a long receipt, or a series of screenshots, be grouped by time and overlapping text?

## What works today

| Part | State |
|---|---|
| Photo on the daily page | Works: Attach, or share to Anthorum and "Attach to today" (`_attachFile`). A tag or a project link goes on the same line by hand. |
| Reading it | Missing. The screenshot reader looks only in its own upload folder, never in `assets/`. |
| Screenshot reader on a photo | Reads any image put in its folder and takes the date from the photo, but the result is a separate screenshot note without the tag or project. |
| Receipt details | Missing: it extracts title, tags, places and events, not shop, date, total, tax. |
| Bank and card words | The reader skips a picture whose text has words such as "card number" or IBAN. A paid receipt can be skipped. |
| Phone scanner | Flattens a page and has collections with own fields. One scan is one page; no scan of several photos. |
| Several pictures as one | Missing everywhere. |

## Test on real screenshots

Run on the owner's Mac; only counts left it. 2,876 screenshots, 1,081 pairs of neighbours at most 2 minutes apart.

| Method | Result |
|---|---|
| Comparing the pixels | 23 pairs are clearly one screen scrolled down (20 series, the longest of 5), all at most 25 seconds apart. With a looser limit, 37. |
| Comparing the text already read | Marks 147 pairs and finds only 11 of those 23. The rest share menus and headings, or were read slightly differently. |

So for screenshots: time first, then pixels. Text alone groups the wrong ones. The pixel result was not checked by eye. Photos of paper were not tested: there is no set of overlapping receipts yet, and pixels will not line up there (angle, creases).

## What others do

| Tool | Reading and fields | Several pictures of one thing |
|---|---|---|
| [TaxHacker](https://github.com/vas3k/TaxHacker) (MIT) | vision model, also local; date, amount, vendor, items; own fields with own prompts; projects | not described |
| [paperless-gpt](https://github.com/icereed/paperless-gpt) (MIT) | vision model; fills chosen fields | pages of one file, page by page or the whole file at once |
| [Immich 2.2](https://linuxiac.com/immich-2-2-released-with-ocr-search-faster-web-layouts/) | reads every new photo by itself, search by text | no |
| [image-stitch](https://github.com/nocoo/image-stitch) (MIT) | none | joins by matching picture features; the user picks files and order |
| [Tailor](https://apps.apple.com/app/tailor-screenshot-stitching/id926653095) (closed) | none | finds and joins overlapping screenshots by itself |

From their own pages; no code was read. **Take:** read every added picture (Immich), fields per kind of document (TaxHacker), all pages in one request (paperless-gpt), find series without being asked (Tailor). **Leave:** a separate bookkeeping app, and stitching photos of paper into one image.

## Recommendation

**ID.9 Read any added picture.**
- The reader also takes pictures attached to pages. The picture stays where it is; its text and details go to a small note beside it, as audio transcripts do. The note takes over the tags and project of the line the picture is on.
- All added pictures, not only tagged ones: a forgotten tag should not lose a receipt. On the owner's own computer only.
- A receipt gets shop, date, total, tax, tax number and way of paying. Receipts are a `ContentList`: filter by project, sort by date, see the sum.
- With a local model, hide card numbers instead of skipping the picture.

**ID.10 Several pictures, one item.**
- Pictures added together in one go are one item. No guessing needed.
- Screenshots: less than 60 seconds apart, same size, pixels continue: join by itself, with Undo. Originals stay.
- Photos of paper: less than 2 minutes apart and some equal lines: ask "One receipt?" in Incoming. Send all photos to the model in one request, in order, and check that the items add up to the total.

Order: ID.9 first, then "added together" from ID.10, then the automatic part. Before building: 10 real receipts, 3 of them long, kept in the vault, to measure how often shop, date and total are right.
