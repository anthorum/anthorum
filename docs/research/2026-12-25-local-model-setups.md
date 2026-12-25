# Local models: Glimmer against Gemma on the Mac, and recommended setups

25 December 2026. First cut of the "recommended for this device" list (LB.8); the full benchmark (LB) is still to run.

## Muse Glimmer 1.5 30B against Gemma 4 12B

MacBook Pro M4 Pro, 24 GB. One model in memory at a time, temperature 0, the workers' own prompts, made-up texts and
a third of `tool/championship/lang_bench/data.jsonl`. Gemma: `gemma4:12b` in Ollama 0.40.26, thinking off.
Glimmer: Unsloth UD-Q4_K_XL in llama.cpp b13171, 16k context, reasoning `low` (it cannot be switched off).

| Job | Gemma 4 12B | Glimmer 1.5 30B |
|---|---|---|
| Finding people, places and projects (6 days, 25 names) | 25/25, 5.2 s per day | 25/25, 28.1 s per day |
| Summary and tags (4 notes, 22 facts) | 18/22 facts, 2.7 s, weak tags (dates, numbers) | 22/22 facts, 28.2 s, good tags |
| Into European Portuguese (24 lines) | no Brazilian forms, 0.4 s per line | no Brazilian forms, 2.8-3.0 s per line |
| Correcting Portuguese (12 lines) | all errors fixed, 0.8 s | all errors fixed, 6.2 s |
| Out of Portuguese (10 lines) | ru 0.91, en 0.74 similarity, 0.4 s | ru 0.91, en 0.87 similarity, 3.3 s |
| Reading screenshots (5 made up, 27 lines) | 27/27 lines exact, 6.1 s each | not tested, see below |
| Lowest free memory | 41% in the screenshot run | 9% |

Read with care:
- The samples are small and one run each. Name finding, correction and screenshots hit the ceiling, so they do not
  separate the models. The English gap rests on 4 lines.
- Glimmer's summaries were longer (65 words against 42), which helps it keep facts.
- Glimmer needs a separate vision file (1.66 GB) for screenshots. It was not downloaded, and 9% free memory
  (about 2 GB) leaves no safe room for it.
- In Gemma's first run, swap grew by 5 GB as the screenshots started and the guard stopped it. The cause is not
  known. The screenshots alone then ran with no swap growth.

Decision: Gemma stays the Mac's model for every text and screenshot job. Glimmer runs on this Mac but is 5 to 10 times
slower and leaves too little memory for other apps.

Versions on 25 December: `gemma4:12b` is the current build (the MLX one Ollama gives Macs), and no Gemma newer than 4
was found. Glimmer 1.5 comes only as 30B; the smaller files are the same model compressed harder (from 10.7 GB).

## Recommended setups

"Measured" is our own result; "to test" is a candidate from the benchmark plan.

| Machine | Job | Model | Basis |
|---|---|---|---|
| Mac, 24 GB | Tags, names, summaries, translation, phrases, screenshots | `gemma4:12b` in Ollama | measured, 21 and 25 Dec |
| Mac, 24 GB | Voice notes | Whisper large-v3-turbo (faster-whisper) | measured, 21 Dec |
| Mac, 24 GB | Search | `bge-m3` in Ollama | in use, not compared here |
| Studio PC, RTX 5080 16 GB | Default for text | Qwen4-35B-A3B UD-IQ1_S | measured, 16 Dec; accuracy of tags still to score (RC.14) |
| Studio PC | Screenshots | Qwen4-35B-A3B UD-Q4_K_XL | current setting; to test (SM.2) |
| Studio PC | Portuguese phrases, paper forms | gemma-4-26B-A4B | measured, Nov and 2 Dec |
| Studio PC | Phrase audio | Chatterbox | measured, Nov |
| Windows laptop, 16 GB, no graphics card | Text and screenshots | Gemma 4 E4B or Qwen3.5 4B | to test (LB.5) |
| Windows laptop | Voice notes | Whisper large-v3-turbo | to test (LB.5) |
| Phone | Everything | none on the phone; the Mac or PC does it | measured, 10 Nov: Gemma 4 E2B found 5% of names at 210 s per day |
