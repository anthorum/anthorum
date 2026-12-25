# 0007 - Graph topics group tags only on real overlap, and ask only about real topics

- Status: accepted
- The number 0007 was given twice; the other record is [Search is part of Library](0007-search-is-part-of-library.md). Both keep it, because older notes name them by file.
- Date: 2026-12-13

## Context

Incoming showed graph topic changes that made no sense: `open-source` + `unsloth` + `ошибка` as one topic, `local-models` into `tech-software` (a topic of 3D art tags), `chat` + `thesis`. Topics come from label propagation over tag co-occurrence, where two tags were linked as soon as they shared 3 notes. A read-only check of a real vault (13,360 notes, 834 tags on 5+ notes, `packages/anthorum_core/tool/cluster_explain.dart`) showed why:

- `unsloth` (7 notes) shares 3 notes with `fine-tuning`, `ai-ml` and `llm`; `ошибка` (21 notes) shares 3 with `web-development`; `local-models` (7 notes) shares 4 with `tech-software` (1,319 notes). Three shared notes out of hundreds is chance, but it was enough for a link, and label propagation then chained everything into a 313-tag `open-source` topic and a 246-tag `tech-software` topic.
- `chat`, `thesis` and `worklog` sit on nearly the same notes (cosine 0.93 to 0.96): that grouping is real.
- Every card came from a topic of one tag joining another topic, which the change matcher counted as a merge (a one-tag topic is always "half inside" its new topic).

## Decision

1. **A tag link needs a cosine of at least 0.2** (`shared / sqrt(notesA * notesB)`, `kCommunityMinCosine`) on top of the 3 shared notes. On that vault the biggest topic drops from 313 to 55 tags, `unsloth`, `ошибка` and `local-models` stay alone, `chat`/`thesis`/`worklog` stay together.
2. **Incoming asks only about real topics**: a merge needs at least two joining topics with two or more tags, a split at least two parts with two or more tags (`isTopicChange`). One tag joining or leaving a topic is applied without a card.
3. **The snapshot records its grouping rule** (`grouping: cosine-0.2`). When the rule changes, the next cluster run starts over from the new grouping instead of asking about every difference.
4. **Cards are two short lines**: the topics (`chat + thesis`, `ai → agents`), then what happens and up to four sample tags, with accept and reject as icons (frame `incoming_topic_changes`).

Language is not a rule: tags in different languages group when they share notes, which is right for a bilingual vault.

## Consequences

- More tags stay as their own one-tag topic (277 of 364 on that vault). Territory and topic colours show more small cells.
- The first cluster run after the update rewrites the topics once, with no cards.
- Changing `kCommunityMinCosine` must change `kClusterGrouping`.
