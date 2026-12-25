# Audit E: the self-learning and healing layer

25 December 2026, at main d82bbb5. Asked by the owner after the full audit of the same day (A to D), which only touched this layer. Counts are from the owner's vault on the Mac, read only; they are totals, no note content.

## Short answer

The layer exists and its design is sound: what the app learns or repairs is a line in a plain log, can be undone and syncs. Today it is not shown to work and partly does not run.

## What exists

| Part | What it does | Where it runs | Used so far |
|---|---|---|---|
| Link learning (`packages/anthorum_core/lib/src/enrich.dart`, `EnrichMemory`) | Counts which name was linked to which page, keeps rejects, uses what appears together; rebuilt from the logs each time, no model is trained | App. The mentions it works on come from `tool/enrich_worker.py` on the Mac with an AI server | 476 accepts, 5 rejects |
| Heal engine (`heal_detect`, `heal_apply`, `heal_record`, `heal_run`, `heal_actions`, `lib/workspace_heal.dart`) | 13 checks for broken links: 8 fix by themselves, 5 make a card; log first, undo, a run that leaves more broken links is undone | Automatic fixes only on the desktop claimed with `anthorum heal --claim`; phones show cards | 51 fixes on 3-8 Dec, none since; no card decided; no undo |
| Nightly health report (`page_format.dart`) | Formatting leftovers, missing headers, compile errors | Mac job | The same 319 formatting findings each night since 4 Dec |
| Agent memory (`fact_store.dart`, `agent_facts.dart`, ADR 0009) | Agents propose, the owner accepts, each use is checked against the cited file | App, CLI, MCP | 40 accepted; three test stages showed no effect |
| Other repairs | Header repair on save, duplicate ids at indexing, line merge in sync, conflict store, `repair-merges`, format fix proposals, Python dedupe and dead link tools | App, CLI, Mac scripts | Not counted |
| Numbers | `tool/enrich_learning.py`, `proposal_metrics.py`, `decision_metrics.py` | Mac, by hand | No regular run |

## Findings

1. **Healing went quiet and nothing shows it.** The heal log ends on 8 December. Nothing says when the healer last ran.
2. **Two repair systems.** The health report has scripted fixes but is not part of the heal engine: no automatic tier, no shared log. About eight repair paths write three kinds of log.
3. **No negative examples.** 476 accepts (337 of model suggestions, 101 by the app for exact matches) against 5 rejects, on 20 days. The alarm above a 90% accept rate, advised on 9 December, was never built.
4. **The count of shown offers is unreliable.** 3,640 of 3,964 rows are from one day (4 November); December has 144.
5. **No proof that it learns.** The link test of 4 December showed no effect and had a flawed design; its repeat waits for a labelled set. The memory pilot showed no effect.
6. **It learns in one place.** Repair cards, Incoming dismissals, format fixes, duplicate choices and edits after an accept teach it nothing. Automatic accepts were never sampled.
7. **One person, one machine.** Mentions need the Mac worker and an AI server; automatic repair needs a desktop and a command line claim.
8. **Agents write directly.** In December the MCP log has about 200 direct writes to notes, tasks and records (`edit_note`, `daily_append`, `add_task`, `update_task`, `upsert_record`) and no accepted proposal: the 33 rows named `accepted` are tasks that `add_task` wrote directly under that action name. The 198 work-log entries (`save_conversation`) are meant writes and are not counted. Facts are the exception.
9. **A correction does not travel.** A changed note drops its old mentions and an edited fact leaves memory, but nothing tells agents and other devices that what they built on a corrected or deleted note is stale.
10. **Nobody can see or undo what was learned.** No screen, no "forget".
11. **Trust of what comes in.** Shared folders, packs, drops, feeds and cloud agents feed the same proposals; at 99% yes the gate is weak. A risk, not tested.
12. **Two ideas of the core.** The model of November says "improves from decisions"; the thesis question says "a correction reaches every agent". They were never joined, and the layer has no name, guide or goal.

## What others do

| Source | Practice | For us |
|---|---|---|
| [Paperless-ngx](https://docs.paperless-ngx.com/advanced_usage) | Learns from the owner's filing, only from items out of the inbox; needs enough and negative examples | Count negatives; use "ignored" and "edited after accept" |
| [LLM wiki pattern](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f) | Ingest, query, lint (contradictions, stale claims, orphans); no approval step | Keep approval and undo; add stale-claim checks |
| Memory repair, 2026: arXiv 2605.07242, 2608.10502, 2610.03902, 2611.35443, 2612.11614 | Repair of stale agent memory; re-reading the source beat repair; about a quarter of memories stale after a change | All system-made, one agent, one device: a person's correction across devices is open |
| [StaleBench](https://arxiv.org/abs/2611.19752) | Usual retrieval scores ranked memory policies backwards; a contamination measure did not | Measure stale answers this way |
| [ACE](https://arxiv.org/abs/2510.04618) | Rewriting a memory erodes it; small added updates keep it | Append-only logs stay; nothing rewrites them |
| [LiveAsset](https://arxiv.org/abs/2611.11560) | Learns intent from corrections, checks it applies before use | Learn from edits after an accept |
| Approval studies: [Beck et al.](https://arxiv.org/abs/2509.08514) | Review gates decay; help: tiers by reversibility, batches, random re-checks, time to decide | Add re-checks, timing, an alarm |
| [Self-adaptive systems](https://arxiv.org/abs/2512.04680) (MAPE-K) | Watch, analyse, plan, act over shared knowledge | The frame for the guide; our gap: nobody watches the loop |

## What stays

Learning as counting over plain logs; log first, check, undo in healing; only a person accepts a fact.

## Tasks

SL.1 to SL.12 in `docs/plans/activity-plan.md`, one per finding. The owner ordered all twelve on 25 December, before the first testers.

## Not checked

Whether the Mac's heal job runs; phone and PC logs; other note apps in depth; whether search results go stale after a note changes.
