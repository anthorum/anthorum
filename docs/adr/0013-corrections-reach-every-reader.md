# 0013 - A correction reaches every reader

- Status: accepted
- Date: 2026-12-25
- Extends [0009](0009-agent-memory-verify-first.md): a citation of a note is now checked by content, too

## Context

A decision that cites a note was checked only for "the note exists". After the person corrected the note, agents still got the old decision, marked as unchanged. A missing note could mean deleted or not synced yet.

## Decision

1. **The unit is the paragraph.** What rests on a note keeps the fingerprint of the cited paragraph (`cite_shas`) and where it stood (`cite_places`), never its words. A list item and a heading count as a paragraph. Spaces, line breaks, a move or a rename are no correction.
2. **Each reader checks when it reads.** The corrected note, which sync already carries, is the message. There is no second signal that could get lost.
3. **Hold back, don't label.** `recall` and `explore` give the agent the id and the note to read again, not the old statement. Code citations keep the label `changed`: code changes all the time and is no correction. Claims a model read from a note disappear when their quote does.
4. **The person decides.** Incoming shows what the paragraph says now, with "Still holds" (ties the decision to it) or "Drop".
5. **A deletion writes a receipt** to `_system/corrections/<device>.jsonl`: time, device, note id, fingerprints of the path and paragraphs, no words. A missing note with a receipt is deleted; without one it may still arrive, so nobody is asked.
6. **A check finds leftovers**: `anthorum corrections check`, MCP `corrections`, and Problems for the last two weeks. Earlier versions and logs stay, so that a deletion can be undone, and are counted apart.

## Consequences

- An agent must name the words its proposal rests on: `note:<id> "exact words"`. A note of one paragraph needs none.
- Decisions accepted before this have no fingerprint and say `unknown` for the note until they are decided again.
- A copy for sessions without the vault says from which day it is; its notes can't be checked there.
- A reworded copy of deleted text that doesn't name the note is not found.
