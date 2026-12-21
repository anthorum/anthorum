# Local AI benchmark plan (2026-12-21)

Status: plan only, nothing run yet. **Later:** owner 21 Dec 17:19 made it a future task (focus on current work, MacBook only); the questions below wait. Owner request 21 Dec 17:07. Vault master copy: note `20261221-local-ai-benchmark-plan`.
Roadmap: goal G10, after the graph format work (GF) and sync (G1). Activity plan: section LB.

## Why

1. **Thesis evaluation (G9).** The app claims that plain files + metadata + a graph make small local models more useful. That needs a measurement on the same tasks and the same hardware: model alone vs model inside Anthorum vs model inside other apps.
2. **Articles.** Rui Ramos co-supervises only with real output in good venues. A reproducible benchmark with open data and scripts is publishable on its own and feeds 2-3 of the planned articles.
3. **User settings.** The result is a "recommended for this device" table: which model, which runtime, for which job, per hardware tier. It ships as AI setup packs (`docs/extension-packs.md`, no keys).

## Questions the benchmark answers

| # | Question | Compared |
|---|---|---|
| B1 | Does Anthorum make the same local model more useful? | model alone (A0) vs model in Anthorum (A1), same model file, same machine |
| B2 | How does Anthorum compare with other local-first apps? | A1 vs 5 competitor apps (C1-C5), all on the same local model and runtime |
| B3 | Which model per job per hardware tier? | candidate models per job, per tier |
| B4 | Can our own distilled small model (SLM) replace a big one for its job? | distilled Gemma 4 E2B vs its teacher and vs untrained small models |

Hard rule: **local only.** No cloud model, no cloud account in any arm. Network egress during a run must be zero bytes outside localhost (checked, see Metrics).

## Hardware tiers

| Tier | Machine | Notes |
|---|---|---|
| T1 Mac | The owner's MacBook Pro (Apple Silicon; chip, RAM and macOS recorded at run time) | Runtimes: MLX (mlx-lm, mlx-vlm, mlx-whisper), llama.cpp, Ollama, LM Studio |
| T2 Generic Windows laptop | 16 GB RAM, no discrete GPU, recent Intel Core Ultra or AMD Ryzen 7 with iGPU, SSD, Windows 11 | The median laptop, not a gaming one. Runtimes: llama.cpp (Vulkan/CPU), Ollama, LM Studio, Unsloth Studio. Machine to be found (question 1) |
| T3 Reference (optional) | Lab PC DESKTOP-VDSRH2E, RTX 5080 | Only after the campus opens (4 Jan). Upper bound and teacher model for B4 |

Every run is done plugged in and on battery (T1, T2), because battery life is part of "works on my laptop".

## Jobs and candidate models

Candidates are what is current on 21 Dec 2026. The list is re-checked on the day the runs start (BM.1); new models are added, never silently swapped.

| Job (app feature) | T1 Mac candidates | T2 Windows 16 GB candidates |
|---|---|---|
| Text: tagging, mention linking, day summary, Q&A | Qwen4-35B-A3B (if RAM allows, MLX 4-bit or UD quant), Gemma 4 26B A4B, Qwen3.5 9B | Qwen3.5 4B / 9B Q4, Gemma 4 E4B, our SLM (Gemma 4 E2B distilled) |
| Vision: screenshot to note, photo description | Qwen4-35B-A3B (image input), Gemma 4 26B A4B, Qwen3-VL 8B | Qwen3-VL 4B, Gemma 4 E4B |
| Document OCR: paper forms (loan forms) | as Vision, plus a dedicated OCR model (e.g. PaddleOCR-VL / olmOCR class) | same, smallest that fits |
| Audio: voice notes, tapes (ru, pt-PT, en) | Whisper large-v3-turbo (mlx-whisper / whisper.cpp), Parakeet v3 (25 European languages), Voxtral (13 languages), Gemma 4 E4B audio | Whisper large-v3-turbo (faster-whisper, the current worker), Parakeet v3, Moonshine (English only, smallest) |
| Embeddings: search, related notes | Qwen3-Embedding-0.6B / 4B, EmbeddingGemma (300M), bge-m3 | Qwen3-Embedding-0.6B, EmbeddingGemma, multilingual-e5-small (old baseline) |
| Reranker | Qwen3-Reranker-0.6B (already used for mention linking) | same |

Languages matter: the owner's vault is about 85% Russian, 13% English, 1-2% Portuguese (2026-10-08 embedding benchmark). Every job is scored per language. Portuguese is European only (Brazilian forms count as errors, as in the championship).

Runtimes are part of the result: the same model file is timed in each runtime the tier offers, and the settings guide names the fastest one that is easy to install.

## Arms

| Arm | What |
|---|---|
| A0 Model alone | The model in a plain local chat (Ollama / LM Studio). The tester pastes or attaches the files. This is "without our app". |
| A1 Anthorum | The same model through Anthorum's AI jobs (local endpoint). |
| C1 Obsidian | with Smart Connections (search, related) and Copilot for Obsidian (chat with notes), local Ollama endpoint |
| C2 Logseq | with its local-LLM plugin (logseq-copilot class), Ollama endpoint |
| C3 Reor | local-first AI notes app (Ollama) |
| C4 Khoj | self-hosted "second brain", desktop + local models |
| C5 AnythingLLM Desktop | local RAG workspace over a folder |
| Reserve | Joplin AI, SiYuan, Trilium; InkyCap (closest Typst app, no AI: only non-AI tasks such as import and search) |

To isolate the app from the model, every arm uses **the same model file through the same runtime** (one Ollama or llama.cpp server per run). An app that cannot use a job's model scores "not supported" for that job; that is a result, not a gap.

## Tasks

Eight fixed tasks, each with gold answers. Each competitor gets the tasks it can do.

| Task | Input | Output scored |
|---|---|---|
| L1 Capture a screenshot | 200 screenshots (public web pages, apps, chats with fake people) | a note: title, text, tags, links to existing notes |
| L2 Voice note | 60 audio clips, ru / pt-PT / en, 10 s to 10 min | transcript + summary + tags |
| L3 Find a note | 300 known-item questions | the right note in the top 1 / 5 / 10 |
| L4 Ask the vault | 100 questions | answer + the notes it cites |
| L5 Link mentions | 200 journal days | people, places, projects mentioned, linked to existing notes |
| L6 Sum up a day / week | 50 days, 10 weeks | summary that keeps the facts and invents nothing |
| L7 Read a paper form | 40 filled loan forms (fake data) | field values |
| L8 Related notes | 100 notes | related notes vs the gold links |

## Data

- **Public bench vault** (`Anthorum Bench Vault`): about 2 000 notes in ru / en / pt-PT, written for the benchmark from public sources plus volunteers' consented notes, with screenshots, audio and forms. Published with the gold labels (CC BY), so anyone can rerun it. **Never built from the owner's journal.**
- **Private check set:** the owner's own vault (and the existing gold in `dev/gold/extract-bench/`) is used only to see that the public results hold on real data. Only counts leave it.
- **Held-out set:** 20% of every task is kept unpublished for the yearly competition, so results cannot be tuned to it.

## Metrics

| Kind | Metric |
|---|---|
| Quality | L1/L5/L8: precision, recall, F1, invented links per item. L2: WER/CER per language. L3: recall@1/5/10, MRR@10. L4: answer correct (graded), citation precision. L6: facts kept, facts invented. L7: field accuracy |
| Cost | seconds per item (p50, p95), tokens/s, peak RAM, energy in Wh (macOS `powermetrics`, Windows energy report), battery % per 100 items |
| Effort | install steps, minutes to the first result, clicks per task (counted on a screen recording) |
| Privacy | bytes sent outside localhost during the run (packet capture); must be 0 |
| Robustness | works with Wi-Fi off; works after a reboot; result the same on 3 repeats |

Free-text answers (L4, L6) are graded blind by two judges: the owner and a local LLM judge, with agreement (Cohen's kappa) reported. Disagreements are settled by the owner.

## Protocol

1. **Pre-register** the plan, tasks, metrics and analysis in the repo (a tagged commit, optionally OSF) before the first run.
2. Same model file and quant in every arm of a tier; temperature 0; fixed seed where the runtime allows; context length recorded.
3. Each task 3 times; cold start and warm start timed apart.
4. Scripted where the app has a CLI or API (A0, A1, AnythingLLM, Khoj); human-driven with a written script and screen recording where it has none (Obsidian, Logseq, Reor).
5. Paired comparisons with bootstrap 95% confidence intervals (as in the 2026-10-08 embedding benchmark).
6. Raw results as JSONL next to the harness; the private set's rows stay in the app folder.

Harness: extend `tool/championship/` (already has `extract_bench`, `lang_bench`, `model_bench`) into `tool/bench/` with one runner per arm and a shared scorer.

## Our own small model (B4)

Today: Gemma 4 E2B distilled from Ornith for mention extraction (3 Dec, recall 0.72 / precision 0.69, 3.4 GB GGUF), not in the app.

1. Re-teach from the current default (Qwen4-35B-A3B UD-IQ1_S) on the PC once it is back (T3), same data rules (journal text never in the repo).
2. Score it on L5 (its job) and L6 against the teacher and untrained Gemma 4 E2B / Qwen3.5 0.8B-2B on T1 and T2.
3. If it holds up, add a second distilled job (L1 screenshot tagging, from the teacher's labels).
4. Ship it as a model pack ("small, for laptops") if it beats the untrained small models; say plainly where it loses.
5. Small trial runs can be trained on the Mac (MLX fine-tuning, e.g. mlx-tune) while the PC is down.

## Output for users

A table per tier, kept in the app (Settings, AI, "Recommended for this device") and on anthorum.org:

| Job | Model | Runtime | Why |
|---|---|---|---|
| e.g. Screenshots | model X | MLX | best F1 under 4 s per item |
| e.g. Voice notes | model Y | whisper.cpp | lowest WER in ru and pt-PT |

Each row is one AI setup pack, so a user installs a whole tier's settings at once.

## Yearly competition

- **Name (draft):** Anthorum Local AI Open.
- **Each year:** same eight tasks (new ones added, never removed), a new held-out set, the same reference machines (T1 class and T2 class, recorded).
- **Entries:** a model + settings pack (and optionally an app, for B2-style entries). The runner and scorer are open source; anyone can submit.
- **Results:** leaderboard on anthorum.org, a vault report, and a short paper or workshop report.
- **Timeline (suggested):** internal pilot June 2027; first open edition November-December 2027.

## Steps (activity plan section LB)

| Step | What | When |
|---|---|---|
| LB.0 | This plan; owner answers | 21 Dec |
| LB.1 | Re-check model and competitor lists; pre-register | after G1, early Jan |
| LB.2 | Public bench vault + gold labels (L1-L8) | Jan |
| LB.3 | Harness `tool/bench/` (arms, scorer, energy, egress check) | Jan |
| LB.4 | T1 Mac runs: A0, A1, B3 model picks | late Jan |
| LB.5 | T2 Windows runs | Feb (needs the laptop) |
| LB.6 | Competitor runs C1-C5 on T1 and T2 | Feb |
| LB.7 | SLM track (B4) | Feb, after the PC is back |
| LB.8 | "Recommended for this device" packs in the app | Mar, before G8 public test |
| LB.9 | Write-up for the thesis (G9) and the article series | Mar |
| LB.10 | Competition pilot | Jun 2027 |

## Questions for the owner (suggested answers)

1. Which Windows laptop for T2? Suggested: borrow an ordinary 16 GB laptop with no GPU (IADE or a friend); the spec above is fixed either way.
2. Competitors Obsidian, Logseq, Reor, Khoj, AnythingLLM? Suggested: yes; InkyCap only for non-AI tasks.
3. Public bench vault from public sources + volunteers, never your journal? Suggested: yes.
4. Pre-register the protocol before running? Suggested: yes (it makes the article stronger).
5. Competition: internal pilot June 2027, first open edition end of 2027? Suggested: yes.
6. Start LB.1 in early January, after sync (G1)? Suggested: yes. Mac models for screenshots and audio right now are handled separately (thread "Set up local models on the Mac now").

## Sources (checked 21 Dec 2026)

- Mac models by RAM: https://willitrunai.com/blog/best-llm-for-mac-apple-silicon-2026
- Speech-to-text ranking: https://andrew.ooo/answers/best-local-speech-to-text-models-2026-ranked/
- Embeddings and rerankers: https://agentpedia.codes/blog/best-embedding-and-reranker-models-for-rag-agents-2026
- Gemma 4 sizes and audio/vision: https://ai.google.dev/gemma/docs/core/model_card_4
- Qwen4-35B-A3B: https://braindetox.kr/en/posts/qwen4_on_device_release_2026.html
- Notes apps with local LLMs: https://www.promptquorum.com/power-local-llm/local-llm-knowledge-retrieval-compared
- Earlier own data: `docs/2026-10-08-embedding-benchmark.md`, `tool/championship/`, project notes on the 16 Dec championship and the 3 Dec distillation.
