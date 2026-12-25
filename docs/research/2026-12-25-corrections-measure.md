# Does a correction reach every reader? (SL.9)

Date: 2026-12-25. Decision: [ADR 0013](../adr/0013-corrections-reach-every-reader.md).

## What others do

Read from the papers and project pages; no code was copied.

| Work | What we took | What we left |
|---|---|---|
| [MemoRepair](https://arxiv.org/pdf/2605.07242) | hold back everything affected first | automatic repair |
| [Repair or re-read](https://arxiv.org/pdf/2610.03902) | the agent reads the source again | |
| [Descendant repair](https://arxiv.org/pdf/2611.35443) | tie to the passage: linking whole notes marks far too much | |
| [Graphiti](https://www.getzep.com/blog/how-zep-tracks-provenance-in-agent-memory/) | nothing left to rest on means withdrawn | its own store |
| [OpenWiki](https://langchain.com/blog/self-correcting-memory-openwiki) | compare a stored version with the source, no model | the agent corrects the page itself |

Gap this closes: in what we read, none starts from a person correcting their own record, and none tests a second device.

## How to measure

In `packages/anthorum_core`:

- `dart run tool/measure_corrections.dart` makes two made-up vaults with 100 decisions, corrects 30 paragraphs, deletes 10 notes, edits 30 notes elsewhere, and asks `recall` on both devices. "Checks off" is the same `recall` over decisions without a fingerprint, so both answers have the same layout.
- `dart run tool/measure_corrections.dart <vault>` prints totals from a vault's own logs: deletions, minutes until another device met one, decisions held back, "Still holds" answers (false alarms) and leftovers. Numbers only, no ids and no text.

## First run

| Checks | Device | Old text given | Held without need | Leftovers |
|---|---|---|---|---|
| on | first | 0 of 40 | 0 of 60 | 0 |
| on | second | 0 of 40 | 0 of 60 | 0 |
| off | first | 30 of 40 | 0 of 60 | 0 |
| off | second | 30 of 40 | 0 of 60 | 0 |

With the checks off the 10 deletions are still caught, because a missing note was always noticed.

## Limits

- This shows that the mechanism does what it says on simple notes. It is no result about models: what an agent answers after a correction needs a run with real agents.
- The second device here gets copied files. `test/corrections_two_devices_test.dart` does it with the real sync.
- An edit that changes the sense in another paragraph is missed. A reworded typo in the cited paragraph is a false alarm. Neither is in the made-up vault; the vault's own logs count the false alarms.
- Words already in an agent's context can't be taken back. It hears of the correction at its next call.
