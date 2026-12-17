# Plan: Digitisation extension (scan + collections)

Andre, 2026-12-14: "if we add scan from phone with paper detection and autocorrection of distortion will it help to improve result? ... we can add section with digitalization archives. scan + collections." Designed step by step in one session; every choice below is his.

## Decisions (Andre, 2026-12-14)

| # | Question | Choice |
|---|---|---|
| 1 | What papers | Lab loan (request) forms first; any paper later. Collections are general; the loan form is one collection type with a field reader, other papers get plain text. |
| 2 | Where photos live | Their own **Archive vault**, not the journal vault. Photos never go to Nextcloud, Supabase or Firebase. |
| 3 | Page detection and flattening | **On the phone, our own Scan screen + OpenCV** (`opencv_dart`), designed in FigCraft. Not Google ML Kit's ready screen. |
| 4 | Images kept per scan | The **original** and the **flat colour page**. Black and white with contrast and gamma is a view and print filter, made on the fly; Gemma reads colour. |
| 5 | Reader on the PC | The **tylog-form-ocr** script watches the Archive vault folder on the Studio PC (Gemma on Unsloth Studio) and writes results next to each scan. |
| 6 | Review | **In TyLog**: scan beside its fields, fix, mark reviewed. Only reviewed text rows (no photos) go to openlabtwin. |
| 7 | Code | `packages/tylog_scan` in this repo, next to `tylog_audio`; a switch under Settings > Extensions > Built in, off by default (like OpenLabTwin, EXT.3). |
| 8 | Existing 113 photos | **Imported into the Archive vault**, flattened on the PC with the same OpenCV steps, read again, reviewed in TyLog. openlabtwin sheets 7–111 are replaced by the reviewed rows. |

Change on 2026-12-14 (build): page detection and flattening are pure Dart (`packages/tylog_scan`: Otsu threshold, largest bright region, four extreme corners, homography warp; levels + CLAHE + gamma for the view filter), not `opencv_dart`. `opencv_dart` 2.x builds OpenCV from source in every app build (it failed to fetch in the cloud build and would add a long native build to CI and tens of MB to the APK). The screen is still our own FigCraft screen, as decided; the PC side (tylog-form-ocr) keeps OpenCV in Python.

Change on 2026-12-15 (DS.19): the bright-region detector merged a white page with a white desk (P30: 4 of 4 outlines wrong). Detection now works on edges (`page_detect.dart`): luma and chroma gradients scaled to each channel's noise (paper is a little bluer than a desk), thin edges, a Hough transform where each edge votes near its own direction, every pair of near-parallel lines times another pair as a candidate outline, scored by side support that steps one way all along and reaches the corners, size, and closeness to the last frame. It runs on 320 px frames (240 loses faint edges, 480 splits them); stills sharpen the corners on a 960 px copy. The bright region stays as one candidate. ML segmenters (ML Kit document scanner, DocAligner) were not taken: ML Kit brings its own screen and Android only, DocAligner needs an ONNX runtime in the app; revisit if edges fail on real use.

Change on 2026-12-15 (DS.20, A24 round): a page edge on a white desk can be only a 2-level shadow, too weak for edge pixels. Each side is now also scored by a strip test: the mean of a thin strip inside minus outside, on each channel high-passed and scaled to its noise, best channel per side. It is too slow for every candidate, so ranking runs in three passes (edges only, strips on the top 40, a small corner search on the top 4). Stills detect at 320 and 288 px with the live outline as a candidate, and keep the live outline when their own result disagrees and scores no better. AutoCapture re-arms only after 4 frames in a row that differ from the taken sheet and never takes a frame that matches it. The capture screen has a Flashlight button (torch mode).

Transport: P2P sync (released 0.38.2, WebDAV over an iroh tunnel) between the phone and the Studio PC; Nextcloud stays possible for other users. The Linux node is not used for now (Andre: "for now we can use windows pc").

## Facts checked on 2026-12-14

- P2P syncs **only the vault open in the app** (`P2pService` serves `vault.storage` of the open vault). So the phone has the Archive vault open while scanning, and the PC needs the Archive vault open in a TyLog that is paired with the phone. The PC's TyLog normally has the journal vault open: DS.9 settles this before anything else depends on it.
- P2P open items (activity-plan "P2P sync port"): battery and network cost with a paired peer idle; the real-vault decision. The Archive vault holds no journal text, so it is a safe first real use.
- Extensions: built-in switches live in `_system/settings/extensions.json` (`{"enabled": {...}}`, per vault). `mobile_scanner` (QR) is already a dependency; no `camera` package yet.
- `opencv_dart` 2.3.3 (2026-11-24) is FFI OpenCV 4 for Flutter. Android APK size and Windows build must be measured (DS.2).
- The vault watcher (VW.1) re-reads `.typ` files written by other tools within about 1.5 s on desktop; Android rescans on resume.

## Archive vault layout

```
collections/<collection>.typ              # name, type (loan-form | paper), description
scans/<collection>/<id>.typ               # one note per scan: image, status, fields, text
assets/scans/<collection>/<id>/original.jpg
assets/scans/<collection>/<id>/page.jpg   # flat colour page, cropped to the paper
assets/scans/<collection>/<id>/reading.json  # written by the PC reader
```

`<id>` is `yyyymmdd-hhmmss-<4 hex>`. Scan note status: `new` (phone) → `read` (PC wrote `reading.json` and the fields) → `reviewed` (a person) → `sent` (rows are in openlabtwin). A scan with `skip: true` (not a form, duplicate) is never sent.

## Tasks

Gates: `flutter analyze`, the package's tests, `test/design/screen_inventory_test.dart`; Python with `uv run`. Every new screen gets its FigCraft frame (light and dark), `design/screens.json` entry and screen test in the same change.

- [x] **DS.1** Layout and status model in `tylog_core` (pure Dart): paths, ids, note read/write, status moves. DONE WHEN unit tests cover create, read, each status move and `skip`. Done: `packages/tylog_core/lib/src/scan_archive.dart`, 6 tests.
- [ ] **DS.2** `opencv_dart` spike: page quad detection (Canny + largest 4-point contour, fallback to the full frame) and perspective warp on 10 f8b photos and 5 batch01 photos, on Android (P30 `.profiletest`) and Windows. DONE WHEN times per photo and the APK size increase are in this file, and Andre has seen the before/after images.
- [x] **DS.3** `packages/tylog_scan` skeleton + Built in switch `scan` (off by default) + Archive vault creation (Vaults sheet: "New Archive vault"). DONE WHEN the switch hides and shows the Digitisation entry and a widget test covers both. Done: `packages/tylog_scan`, switch `scan` (Extensions > Built in), More > Digitisation. Archive vault: an ordinary vault made from the Vaults sheet; no special creation step.
- [ ] **DS.4** FigCraft frames first: Collections list, Scan screen (live camera, edge outline, shutter, page count), Page check (corners to drag, B/W preview toggle), Scan review (page beside fields). Compact rule: controls in the app bar or at a row's end, content dominates. DONE WHEN the frames are in `design/figcraft/specs/` and built in the live FigCraft document. Done in the repo: specs `scan_*` (light and dark), `test/design/scan_frames_test.dart` (12 pass), `settings_extensions` redrawn with the switch. Building them in the live FigCraft document on the Mac is left.
- [ ] **DS.5** Scan screen: camera preview with live outline (detection on a downscaled frame), auto-capture when the outline is steady, manual corners, save `original.jpg` + `page.jpg` + note. DONE WHEN screen tests pass and a P30 `.profiletest` run scans 5 real forms. Code done (camera plugin, live outline on 240 px luminance frames, auto capture after 4 steady frames, corner editor). P30 run left.
- [x] **DS.6** View filter: greyscale, CLAHE contrast, gamma slider; also used for print/PDF of a scan. DONE WHEN a unit test checks the filter on a fixture and the review screen toggles it. Done: levels, CLAHE, gamma; tests in `packages/tylog_scan/test/page_test.dart`.
- [x] **DS.7** Collections screen: list, new collection (name, type), count by status. DONE WHEN screen tests pass. Done.
- [x] **DS.8** Review screen: page beside the reader's fields (loan form: date, person, student number, course, lines), edit, Reviewed, Skip. DONE WHEN screen tests pass and edits are written to the note. Done; `test/scan_screens_test.dart` covers prefill and save.
- [ ] **DS.9** PC side of P2P for the Archive vault: decide and build either (a) a second TyLog profile on the PC that keeps the Archive vault open, or (b) a desktop option to serve a second, not-open vault over P2P. DONE WHEN the phone's Archive vault syncs to the PC while the PC's journal vault stays open, measured (seconds per scan, MB).
- [x] **DS.10** tylog-form-ocr `watch` mode (tylog-form-ocr repo): watch `scans/*/` for status `new`, flatten again if needed, read `page.jpg` with Gemma, write `reading.json`, fill the note's fields, set `read`. Pause and restore Studio models the way `studio_batch.py` does. DONE WHEN 5 phone scans go `new` → `read` without a hand step. Done: tylog-form-ocr PR 2, `form-ocr scan-watch`.
- [ ] **DS.11** Import the 113 existing photos into the Archive vault (collection `iade-loan-forms`): original kept, `page.jpg` from the DS.2 OpenCV steps (batch01 undistorted first), status `new`, duplicates and non-forms marked `skip`. DONE WHEN 113 scan notes exist and the reader has run on all of them.
- [x] **DS.12** Send to openlabtwin (openlabtwin repo, `scripts/import_form_ocr.py` or a new `scripts/import_scans.py`, run on the PC): reviewed scans become reviewed `archive_sheets` + `archive_loans` (text only), status `sent`; sheets 7–111 from 0054 are replaced, not duplicated. DONE WHEN a dry run lists the rows and a test covers the mapping. Done: openlabtwin PR 6, `scripts/import_scans.py` + `tests/test_import_scans.py`.
- [ ] **DS.13** Accuracy for the thesis: compare reviewed fields with the first reading (per field, per batch, before and after flattening). DONE WHEN the table is in this file.
- [x] **DS.14** Docs: USER_MANUAL (Digitisation), docs/extension-packs.md (Built in list), openlabtwin docs (ARCHITECTURE, STAFF-GUIDE, ROADMAP). Done: USER_MANUAL, CHANGELOG, openlabtwin OPERATIONS/ROADMAP/ARCHITECTURE (PR 6); extension-packs.md has no built-in list, nothing to add.
- [ ] **DS.15** Later: any-paper collections (plain text reading, no fields); background sync of a not-open vault on the phone; the Linux node as the store.
- [x] **DS.16** Review on the PC (2026-12-15): counts and Check next, fast black and white (platform decode, filter off the UI isolate, cached, next made ahead), zoom, page beside the fields on a wide window (shared `PictureSplit`), corrections per field stored in scan.json (`corrections: {checked, changed}`) and the reader's accuracy on the collection. DS.13 can sum `corrections` instead of re-comparing.

## Order

DS.1 and DS.2 first (DS.2 decides whether OpenCV on the phone is fast enough). DS.9 next, because the whole flow rests on it. Then DS.3, DS.4, DS.5–DS.8; DS.10 and DS.11 can run on the PC in parallel; DS.12 and DS.13 at the end.
- [x] **DS.21** (2026-12-17) Form collections with their own fields, for the game design PS4 loan forms (a different form; forms may mention patients, so local only). `collection.json` `type: form`, `fields` [{key, label, kind: text|date|number|list}], `template` (scan id of the empty form, never read or checked). tylog-form-ocr `scan-fields` drafts the fields from the empty form (PR 4); `scan-watch` reads form collections with them. App: review inputs per field, fields as note properties (reserved names as `f_<key>`), Table button opens the collection as an entity table (kind `scan`, part of the collection). Scanner Zoom button (1×/2×/3×) for telephoto lenses.
- [x] **DS.22** (2026-12-17) Clipboard: on the a24 the outline took the clipboard (2 of 2 game design forms) and saved the clip's band. When the best outline holds a nested one whose inside is at least 25 levels brighter than the band between them, the nested one wins (score at least 0.75 of the best, ranked by score plus brightness lift), then each side moves inward past dark rows (clip), at most a fifth of the page. Synthetic clipboard test (4 boards); the 10 private real photos detect exactly as before.
- [x] **DS.23** (2026-12-17) Auto capture stalled at 28 saved: game design forms share one print, so the 12x16 page signature matched the last sheet. AutoCapture also re-arms after 5 frames in a row without a page (a hand over it, `swapFrames`) or 4 frames with the outline over 0.08 away from where it was taken (`movedDrift`). Trade-off: the same sheet covered and shown again can be taken twice (Skip > Duplicate).
- [x] **DS.24** (2026-12-17) Hands-free (owner: phone on a holder, just change sheets): `CaptureMode` By hand / Auto / Hands-free 3 s / 5 s (menu in the app bar, kept while the app runs). Page check gets `autoSave`: countdown in the title, any touch stops it. After a hands-free save AutoCapture starts fresh (the sheet changed unseen). Heat (a24 at 51 °C after 20 min while charging): the camera pauses preview and frames during the page check (`ScanCamera.resume`), live frames 4/s instead of ~7/s. Left: one long-lived detection isolate instead of one per frame.
