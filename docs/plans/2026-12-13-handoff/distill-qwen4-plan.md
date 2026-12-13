# Plan: distil Qwen 4 into a small TyLog model

Exported from the old account's Claude Doc on 2026-12-13. Dec 11, 2026

## Summary

A small TyLog model can learn from Qwen 4 through distillation. Qwen 4 35B-A3B becomes the teacher that writes the answers, and a small student model is fine-tuned on them with QLoRA, using the `tool/distill/` pipeline that already exists in TypstSeq.

"Our SLM" here means the enrich model for the phone: the one that reads a journal day and lists its mentions. The pilot from 2026-12-03 (D0-D5) built the data, training and scoring for exactly this job, with Ornith as the teacher. This plan reruns it with a stronger teacher and a smaller student. Screenshot OCR, which Qwen 4 is also best at, is the second candidate and comes only after enrich.

The 1-bit GGUF is fine as the teacher, because distillation only needs its answers, not its weights. Unsloth now says it can also train LoRA adapters directly on Qwen 4 GGUF files, including the 1-bit one (beta, 7 Dec 2026). That would fine-tune the 35B itself, which this plan does not need.

Nothing here starts until Andre says so. The repo graph feature comes first.

## What the earlier runs showed

The Ornith-taught pilot reached 72% recall, short of the 80% target, and its model was too big for the P30. Numbers below are against Ornith's own labels, from `tool/championship/2026-11-25-extract-bakeoff.md`.

| Student | Training notes | Recall | Precision | Invented / day | Result |
| --- | --- | --- | --- | --- | --- |
| Gemma 4 E2B | 3,414 (all), 2 epochs | 0.72 | 0.69 | 0.12 | Best result; flat after 3,000 notes |
| Gemma 4 E2B | 3,000 | 0.73 | 0.68 | 0.10 |  |
| gemma-3-1b-it | 3,000 | 0.40 | 0.32 | 1.96 | Dropped |
| Stock Gemma 4 E2B (no training) | 0 | 0.05 |  |  | Baseline (E10) |

- On the P30, the E2B model as a 3.43 GB Q4\_K\_M GGUF did not finish one day in 41 minutes. A phone model has to fit in about 1 GB.
- Qwen3.5-0.8B was never trained: its kernels need a C compiler, which the Studio's Windows Python did not have.

Today's round (`2026-12-11-qwen4-vision-speed.md`, not yet committed on the Studio) put Qwen 4 at the 1-bit UD-IQ1\_S quant at 267 tok/s, against 85 for Ornith. It scored 7.00 of 7 on the easy vision set and 4.89 of 5 on the hard one, as good as its Q8 build. It has not yet run the extraction or coding rounds, so nobody knows yet whether it labels journal mentions better than Ornith.

## Student model

Qwen3.5-0.8B is the main student, because it is the only candidate that fits the P30's 1 GB budget. Qwen 4 has no small sizes: 35B-A3B is the only open Qwen 4 model so far ([ai-tldr](https://ai-tldr.dev/models/qwen4-35b-a3b/)). Sizes below are approximate GGUF file sizes.

| Student | Q4 size (approx.) | Role | Main risk |
| --- | --- | --- | --- |
| Qwen3.5-0.8B | 0.5 GB | Phone enrich model | Needs a C compiler for its training kernels on Windows: train in WSL, which has gcc, or install the VS Build Tools |
| Qwen3.5-2B | 1.3 GB | Desktop enrich, or phone at a lower quant | May not fit the P30's memory with a long day |
| Gemma 4 E2B | 3.4 GB | Control: same student as the pilot, new teacher | Too big for the P30 |

The E2B control answers one question: does a better teacher raise recall, or was 72% the student's ceiling?

## Training data

The pilot's dataset is kept as it is, and Qwen 4 writes new answers for it. The rows stay private in `~/.tylog/gold/distill/` on the Mac and in the Studio profile, never in the repo, and `projects/thesis` is never read.

- **Notes:** 3,414 training notes, 200 held-out daily days (656 mentions) and 28 check days (the 10 E10 days plus the days with a feedback decision), as `build_dataset.py` already splits them.
- **Teacher answers:** a new `tool/distill/relabel.py` runs Qwen 4 over the training notes with the short prompt from `common.py`, with thinking off and temperature 0. A reply is kept only if every mention sits in its numbered line, the same check the enrich worker makes.
- **Time:** about 2 to 3 hours on the Studio at 267 tok/s. This is an estimate: replies run a few hundred tokens and each note's prompt has to be read first.
- **Optional extras:** the 74 feedback decisions as corrections, and a second label set where Ornith and Qwen 4 agree, which should trade recall for precision.

The held-out and check days also get Qwen 4 labels, so each student can be scored against both teachers.

## Hardware

The Studio PC does all of the relabelling and training. The Mac runs the coding round and the phone test.

| Machine | Job | Notes |
| --- | --- | --- |
| Studio PC (RTX 5080, 16 GB) | Serve Qwen 4 for relabelling, then QLoRA training of the students | One at a time: the 19.8 GB teacher already spills past 16 GB, so unload it before training. Students up to 2B train comfortably here; the pilot's E2B run took about 1.5 hours for 2 epochs. |
| Mac | Coding round (`pi-run.sh` only exists there), launchd jobs, P30 test over adb | Stop the Studio-using jobs while the Studio trains, as `run.sh` does |
| P30 | Final speed and memory test | Target 60 s per day or less, about 1 GB |

Fine-tuning Qwen 4 itself does not fit here. Unsloth's recipe loads the full BF16 checkpoint ([Unsloth guide](https://unsloth.ai/docs/models/qwen4/train)), about 70 GB for 35B parameters. Its new GGUF training path claims the 1-bit build works too, but it is a beta from 7 Dec 2026 with only vendor numbers ([MACCUS](https://maccus.fr/en/unsloth-gguf-training/)). It is worth a separate trial later, not part of this plan.

## Licence

The licences allow it: the teacher and all three students are Apache-2.0, which puts no limits on training other models with their outputs.

| Model | Licence | Source |
| --- | --- | --- |
| Qwen4-35B-A3B (teacher) | Apache-2.0 | [ai-tldr](https://ai-tldr.dev/models/qwen4-35b-a3b/) |
| Qwen3.5-0.8B / 2B | Apache-2.0 | [Hugging Face model card](https://huggingface.co/Qwen/Qwen3.5-0.8B) |
| Gemma 4 E2B | Apache-2.0 since Gemma 4 | [Google Open Source Blog](https://opensource.googleblog.com/2026/03/gemma-4-expanding-the-gemmaverse-with-apache-20.html?m=0) |

The real limit is privacy, not licence. A student trained on journal days can repeat parts of them, so its weights are private like the journal: they stay on the Studio, the Mac and the phone, and are never published or shipped in a TyLog release.

## Evaluation

Each model is scored at four levels with tools already in the repo. A student passes when it finds 80% or more of the teacher's mentions, invents 0.1 or fewer per day, gives valid JSON on 98% of days, and runs a day in 60 s or less on the P30.

| Level | Question | Tool | Data |
| --- | --- | --- | --- |
| 1. Teacher | Does Qwen 4 label mentions better than Ornith? | `tool/championship/run.sh unsloth/Qwen4-35B-A3B-GGUF` (extraction round) | Gold rows in `~/.tylog/gold/extract-bench/` |
| 2. Student vs teacher | How much of Qwen 4 does the student keep? | `tool/distill/train_eval.py` (recall, precision, valid JSON, invented per day) | 200 held-out days, 28 check days |
| 3. Student vs gold | Is the student good enough for real use? | Merged GGUF served on the Studio, added to the extraction round | Same gold rows as level 1, same table as Ornith and Qwen 4 |
| 4. Phone | Does it run on the P30? | `tool/distill/score_p30.py` | 10 short E10 days, time and peak memory |

The same `run.sh` call also runs the coding and Portuguese rounds for Qwen 4. The coding round needs the Mac.

## Steps and stop rules

The work takes about two Studio days once it starts, and each step can stop the plan early.

1. **Teacher round** (1 to 3 hours, Mac drives the Studio). Run Qwen 4 through the championship.
   - Stop if Qwen 4 does not beat Ornith on extraction. A student taught by it would then do no better than the pilot's 72%. Switching the Studio's enrich job to Qwen 4 for its speed would still be worth doing.
2. **Fix Qwen3.5 training on Windows** (under 1 hour). Train in WSL or install the VS Build Tools, then repeat the pilot's 10-example test run.
3. **Relabel** (2 to 3 hours). Run `relabel.py`, then unload Qwen 4.
4. **Learning curve** (about 1 day). Train Qwen3.5-0.8B on 300, 1,000 and all notes, Qwen3.5-2B on all notes, and Gemma 4 E2B on all notes as the control.
   - Stop the 0.8B line if it stays under 60% recall on all notes.
5. **Phone test** (half a day). Merge the best small student to Q4 and Q8 GGUF and run it on the P30.
6. **Record.** Add the results to `2026-11-25-extract-bakeoff.md` and the activity plan, and write a decision record if the phone model is adopted.

If enrich passes, screenshot OCR is next. Qwen 4 is the vision champion, and the Mac's current fast reader is the stock `qwen3.5:2b`.

## Sources

- [Qwen4-35B-A3B model summary (ai-tldr)](https://ai-tldr.dev/models/qwen4-35b-a3b/)
- [Unsloth Qwen4 fine-tuning guide](https://unsloth.ai/docs/models/qwen4/train)
- [Unsloth GGUF training report (MACCUS)](https://maccus.fr/en/unsloth-gguf-training/)
- [Qwen3.5-0.8B model card](https://huggingface.co/Qwen/Qwen3.5-0.8B)
- [Gemma 4 Apache-2.0 announcement](https://opensource.googleblog.com/2026/03/gemma-4-expanding-the-gemmaverse-with-apache-20.html?m=0)
- TypstSeq: `tool/distill/`, `tool/championship/2026-11-25-extract-bakeoff.md`, `docs/plans/activity-plan.md` (D0-D5), and `tool/championship/2026-12-11-qwen4-vision-speed.md` on the Studio
