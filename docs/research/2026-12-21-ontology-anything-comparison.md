# ontology-anything vs our repo map (2026-12-21)

[gogoymh/ontology-anything](https://github.com/gogoymh/ontology-anything) (Rust, Apache-2.0, read at its 21 Dec 2026 head) turns any file into an entity/relation graph and records the source of every fact. Code is one input among many. Our repo map (`lib/repo_map_service.dart`, `anthorum_core` `repo_map.dart`) maps one GitHub repo per project note.

| | ontology-anything | Our repo map |
|---|---|---|
| Function call edges (`CALLS`) | yes | no: imports and declarations only |
| Dart, GDScript, Godot `res://` | no Dart | yes, 97-100% vs the Dart analyzer (`2026-12-12-repo-map-parity.md`) |
| Pinned to a commit, change since last map | no | yes |
| Saved in the vault, synced to every device | no | yes |
| Linked to project note, board, GitHub issues | no | yes |
| Source of every fact | file, line, page, cell, frame, timestamp | file and line |
| Quote check: a model's fact is kept only if its quote is in the source, else `held` with a reason | yes | not needed (no LLM) |
| PDF, Office, audio, video, chats, calendars, contacts, Obsidian notes | yes | no |
| Re-runnable benchmarks | yes (Re-DocRED, KLUE-NER) | own parity check vs graphify and the analyzer |
| Export JSON-LD, Turtle, Neo4j, GraphML, Mermaid | yes | no |
| Local models (Ollama, OpenAI-compatible) | yes | no LLM needed |

Worth taking (ideas, not code): call edges (RM-OA.1), the quote check for every LLM extraction (RM-OA.2), Mermaid/GraphML export (RM-OA.3). Not worth taking: the media pipelines and 17 strategies (core bloat).

Owner 2026-12-21: add to the plan, build later; a colleague will help test on her thesis project data (documents, not only code). Items: `docs/plans/activity-plan.md` section "Ontology-anything ideas (RM-OA)".
