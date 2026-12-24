# Role tests every day

Goal (owner, 23 Dec 2026): the role tests run almost daily, as part of the one test package (`packages/button_walk`), so that another app can take them over, with results in numbers. Roadmap: FAST.36.

## Why it took more than a day

Each role drove the phone again and sent every screen to a model again, for each persona, font size and round. And most of what came back was wrong: of the claims checked on 21 December, all were false.

## The new way

1. **One walk, one picture per page.** The every-button walk opens nearly every page anyway. It photographs each new page and writes its elements down.
2. **Measure what can be measured.** Size, name, cut text, overflow, contrast, a sheet without a way out, words a persona should not meet: code decides these, on every page, in light and dark and with large text. No model.
3. **Ask the model only what is left**, once per page for all roles, as closed questions. A finding must name an element of the page; one that names nothing on the page is dropped.
4. **Only changed pages.** The answer for a page is kept until its look, the questions or the model change.
5. **The reviewer is tested too.** The trial shows it made-up pages, each with and without a planted fault. A question that misses the fault or accuses the good page is not trusted: its answers are counted, not listed.
6. **Verdicts stay.** A finding marked real or false keeps that mark, so a day's report lists only what is new.

## Compared with others (24 December 2026, from their pages and papers)

| What | Taken | Left out |
|---|---|---|
| `synthux` (MIT): persona and heuristic review in Chrome, also with Ollama | personas as data, local model | scores of 0 to 100 without a check whether they are right; Chrome only |
| `golden_lens` (MIT): names the widget behind a changed picture | compare with the last run, small differences don't count | needs stored pictures for each page |
| Flutter's own accessibility guidelines | sizes, names and contrast by code | they stop at the first page and give no numbers |
| UICrit (arXiv 2407.08850): 13% of a model's free comments were valid; examples and places on the picture help | closed questions, element numbers | fine-tuning |
| Synthetic heuristic evaluation (arXiv 2507.02306): a model finds more than one expert but adds many false alarms, a lot of them from misread controls, and repeats itself across pages | give it the element list; one finding for the same fault on many pages | free-form reviews |

None of them measures its reviewer against planted faults, and none skips unchanged pages. Those are the gaps this closes.

## Files between the parts

`<out>/shots/shots.jsonl`, one line per page, picture beside it:

```json
{"id": "s012", "page": "TaskSheet", "kind": "HomeScreen>TaskSheet||over:New task", "picture": "s012.png",
 "width": 360, "height": 780, "platform": "phone", "overlay": true,
 "elements": [{"n": 1, "label": "Save", "role": "button", "x": 300, "y": 40, "w": 48, "h": 48, "selected": false, "enabled": true}],
 "measured": [{"check": "M-CUT", "element": 4, "label": "Move to app st", "what": "text is cut", "variant": "large"}]}
```

`role`: button, field, text, header, image. `variant`: base, dark, large (text 1.5). Sizes in dp. `measured` checks: M-SIZE (under 48 dp on a phone, 24 on a desktop), M-NAME (no name), M-CUT, M-OVERFLOW, M-CONTRAST, M-CLOSE (sheet or dialog with no Close, Cancel, Done or Back), M-MENU (menu with more than 10 entries or cut by the window), M-WIDE (sheet over 640 dp, dialog over 560, menu over 280).

Role files are YAML, `id, title, who, run, runs_on, personas, checks: [{id, check, only?, measured?}]`. `measured: M-CUT` on a check means that code answers it and the model is not asked. Shared roles are in `packages/button_walk/roles/`, an app's own roles and personas in its own folders, named in `button_walk.json`:

```json
"roles": {"team": ["test/personas/team"], "personas": "test/personas", "known": "test/personas/known.json", "about": "Anthorum, a journal and notes app"}
```

## Commands

- `dart run button_walk test <out> --shots`: the walk, with pictures and measurements
- `dart run button_walk roles <out> [--model ollama:gemma4:12b | claude:sonnet] [--against <out>]`: the review of the pictures
- `dart run button_walk trial <out>`: the reviewer against planted faults
- `dart run button_walk daily <folder>`: walk, measure, review what changed, one report, compared with the day before
