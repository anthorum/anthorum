# Audio transcription worker contract

Anthorum queues transcription requests as vault files, following the article-job
pattern. A worker reads the audio and updates the existing `kind: audio` note.

## Job file

Path: `_system/jobs/transcripts/<sha1 of audio path>.json`.
The ID is the lowercase hexadecimal SHA-1 of the exact UTF-8 `audio` path string.
All paths below are vault-relative paths.

| Field | Meaning |
| --- | --- |
| `audio` | Vault path of the audio file. |
| `note` | Vault path of the existing `kind: audio` note. |
| `requested_at` | Request time as a UTC ISO 8601 string. |
| `status` | `queued`, `processing`, `done`, or `failed`. |
| `lang` | Optional ISO language code (e.g. `en` or `ru`). A non-empty value is passed to faster-whisper; otherwise the worker autodetects. On success, replaced by faster-whisper's detected `info.language`. |
| `langs` | On success, the detected language list, with dominant `lang` first. A forced `lang` produces `[lang]`. |
| `model` | Optional transcription model. |
| `finished_at` | Optional completion time as a UTC ISO 8601 string. |
| `error` | Optional error text; required when the worker reports failure. |

The app creates jobs with `status: queued`. What happens when a job is
asked for again: [Sync and failures](#sync-and-failures).

## Worker lifecycle

1. Sweep eligible audio notes according to the settings and local state below,
   then list JSON jobs under `_system/jobs/transcripts/` and select queued jobs.
2. Claim a job by writing `status: processing` to its job file.
3. Read the file at `audio` from the vault and transcribe it.
4. Write the transcript section in the existing file at `note`.
5. After the note write succeeds, set `status: done`.

Preserve all other job fields when updating its status. After the note write
succeeds, store the dominant language in `lang`, the language list in `langs`,
and add `finished_at`.
Language selection is per job through `lang`; the worker no longer takes
a global `--lang` option.
The worker processes queued translation jobs after transcription jobs, so a
translation can use a transcript written in the same run.

Without a forced language, transcription uses `multilingual: true`. After
transcribing, the worker decodes the audio once at 16 kHz and detects the
language of each 30-second window containing segments, grouping segments by
their start time. Each detected language is weighted by the summed segment
duration in its windows. Languages with at least 15% of total speech time are
retained in descending weight order, with the dominant `info.language` always
included first. Detection failure falls back to `[lang]`. A forced language
skips this detection and returns only that language.

## Automatic sweep

The synced settings file is `<vault>/_system/settings/processing.json`:

```json
{
  "schema": 1,
  "audio": {
    "transcribe": true,
    "translate": true,
    "on_the_fly": false,
    "scheduled": true,
    "time": "03:00",
    "translate_to": ["ru", "en", "pt"]
  }
}
```

`transcribe` enables automatic transcription jobs. The processing `translate`
flag is ignored: every recording is translated into `ru`, `en` and `pt`, plus any
extra ISO language codes in `translate_to`; a language that is the transcript's
only language is skipped. Translation needs a configured model. Already queued
jobs still run regardless of these settings.

Each worker invocation starts with a sweep. Its gate opens when `on_the_fly`
is true, or when `scheduled` is true and the current local time has reached
today's `time` (24-hour `HH:MM`) without a completed scheduled sweep today.
This catches up after sleep: waking at 09:00 still runs a 03:00 sweep. A due
scheduled run stays open on every invocation until a sweep creates no jobs and
no job is `queued` or `processing`; only then does it record the local date as
`last_scheduled_date`. This lets transcripts finish and their translations be
created the same night. With both modes enabled, on-the-fly sweeps continue
after that day's scheduled run.

For manual **process now**, write `<vault>/_system/jobs/process-now.json`:

```json
{"requested_at": "2026-10-14T12:00:00Z"}
```

A `requested_at` different from state `last_process_now` forces the sweep gate
open once, then records that value. The worker leaves the request file in
place; use a new timestamp for a new request. This bypasses the time gate but
still respects the `audio.transcribe` flag.

Local worker state is JSON at `workers/transcribe-state.json` in the app folder by default ([app folders](app-folders.md)).
Override it with `--state <path>` (or `run_once(..., state_path=...)`). Missing
or corrupt state is treated as empty. The state stores `last_scheduled_date`
and `last_process_now`; keep it local and use a separate file per vault.

The sweep scans `notes/Audio *.typ`, requiring `kind: "audio"` in the note
header and an audio attachment of the form
`#anthorum.attachment("<path>", kind: "audio")` (or `#tylog.attachment` in older
notes). It unescapes backslash-prefixed
characters, strips leading slashes, and skips missing audio files or paths
outside the vault.

- A missing or whitespace-only `== Transcript` section queues a transcription
  job only when `transcribe` is true, unless its SHA-1 job file already exists
  in any status.
- A non-empty Transcript section plus `lang` in its transcription job permits
  translation jobs, using `langs` as the source
  language list. Missing `langs` falls back to `[lang]` for older jobs.
  A monolingual transcript with `langs: [L]` is already the complete version
  in L, so it skips target L and translates into the other selected languages.
  A mixed transcript with more than one language creates jobs for every
  selected target, including its dominant language, so speech in the other
  languages is translated too. For example, `langs: ["pt", "ru"]` with
  `translate_to: ["ru", "en", "pt"]` creates all three translation jobs.
  An existing `== Translation <target>` heading (even empty) or an existing
  translation job file blocks creation for that target.
- Sweep jobs use the formats below with `auto: true` and `status: "queued"`.
  Existing jobs, including `failed` jobs, are never re-created by the sweep;
  retry failed jobs through the app.

Jobs created by the sweep are processed in the same invocation. Transcripts
completed during that invocation become eligible for automatic translations
on the next sweep (the next minute: the scheduled run stays open until all
jobs are finished, see above).

## AI settings and worker heartbeat

The worker rereads `<vault>/_system/settings/ai.json` on each invocation.
This synced file contains no credentials:

```json
{
  "schema": 1,
  "connections": [
    {"id": "studio", "kind": "openai-compatible", "label": "Computer with Studio",
     "url": "http://ai-computer:8888/v1"}
  ],
  "tasks": {
    "transcribe": {"quality": "best", "model": null},
    "translate": {"connection": "studio", "quality": "best", "model": null}
  }
}
```

Missing, corrupt, non-object, or unsupported-schema settings are treated as
empty. Unknown fields are ignored. The worker uses connection `id` and `url`,
and each task's `model`, `quality`, and translation `connection`.

Transcription precedence is explicit CLI `--model`, then
`tasks.transcribe.model`, then the quality profile, then `large-v3`.
Profiles are `fast: small`, `balanced: large-v3-turbo`, and `best: large-v3`.
The CLI has no model override unless `--model` is supplied.

Translation uses the URL of the connection whose `id` matches
`tasks.translate.connection`; an unknown selected connection fails the job.
For a selected connection, its URL takes precedence over `ANTHORUM_LLM_URL`.
For a selected connection with id `X`, the first non-empty key wins:

1. Environment variable `ANTHORUM_LLM_KEY`.
2. Environment variable `ANTHORUM_KEY_<X>`, with the id uppercased and each
   non-alphanumeric character replaced by `_` (e.g. `my-server` becomes
   `ANTHORUM_KEY_MY_SERVER`).
3. The matching id and address in local `keys.json` in the app folder ([app folders](app-folders.md)), a JSON object such as
   `{"my-server http://my-server:8888/v1": "your-api-key"}`. Another server that gets the same id never gets the key.
   A plain id (`{"my-server": "your-api-key"}`) counts only in a file where no name has an address. Missing or corrupt files are ignored.
4. `providers.<connection id>.apiKey` in `~/.pi/agent/models.json`.

Translation and heartbeat probes use the same key lookup. Keys are never
logged or written to jobs, heartbeat, or worker state. Tests can override the
worker's module-level `KEYS_PATH`. Keys in `ai.json` are not used.
Without a selected connection, the existing
`ANTHORUM_LLM_URL` / `providers.studio.baseUrl` fallback applies.

Translation model precedence is `ANTHORUM_LLM_MODEL`, then
`tasks.translate.model` (both used directly), then automatic selection with
the quality profile as the preferred ID: `fast: ollama/ornith-1.5:9b`,
`balanced` and `best: ollama/ornith-1.5:35b`. `ANTHORUM_LLM_PREFER` overrides
that profile. Missing or unknown quality defaults to the 35b preference.
Automatic selection/loading follows the rules below; without `ai.json`,
translation retains its existing environment and Studio behavior.

### Connection priority (A, B, C)

A task may carry `"priority": ["studio", "chatgpt", "claude"]`, a list of connection ids. The worker asks the
first one and moves to the next only when a connection fails (unreachable, model will not load, empty reply,
quota). Read for `tasks.translate`, `tasks.enrich` and `tasks.phrases`; without it the task's `connection`
(and, for enrich, `fallback_connection`) applies as before. The task's `model` belongs to the first connection;
the others choose their own. A connection that could not start is not asked again within one stage of a job.

Two connection kinds are subscription clients, not servers. They need no key; the worker runs the logged-in
command-line client in an empty folder and passes the prompt on stdin:

| `kind` | Runs | `url` |
|---|---|---|
| `codex-cli` | `codex exec` (ChatGPT subscription) | any non-empty text, e.g. `cli:codex` |
| `claude-cli` | `claude -p` (Claude subscription) | e.g. `cli:claude` |

Mark them `"cloud": true`. With such a connection in a priority list, note text leaves the machine whenever the
earlier connections fail. Speech (transcription, phrase audio) never uses them. The heartbeat reports them as
reachable without probing. The AI > Servers page has a Connection order block for `translate`, `enrich` and `phrases`; saving settings in the app keeps the lists.

## Phrase notes (`#pt`, `#pt-audio`, `#pt-ask`)

`tool/phrase_notes.py`, `tool/phrase_audio.py`. A block of a daily note tagged `#pt` (text) or `#pt-audio`
(text and audio) becomes a practice note in the personal module "Meu português" (`my-portuguese`). The worker
never edits the daily note.

- Tag forms: `#anthorum.tag("pt")`, `#tylog.tag("pt")` or the typed hashtag the editor keeps as text (`\#pt`).
- Block: the tagged line and the more-indented lines under it; a tag alone on a line belongs to the lines above
  it. A dialogue is one line per speaker written `Name: text`; two names get two voices, and an unnamed reply
  goes to the other speaker. A tagged voice recording stands for its transcript (from `notes/Audio <name>.typ`)
  and waits until that transcript exists.
- When: once a day from `processing.json` `audio.time` (default 03:00) or on "process now"; daily notes of the
  last 14 days, untouched for 10 minutes. Jobs: `_system/jobs/phrases/`, then `_system/jobs/phrase-audio/`.
- Output: `projects/my-portuguese/<date>-<hash8>.typ` with `== Original`, then `== Corrected` and `== Changes`
  when the block was written in Portuguese, and `== Translation <lang>` for the other languages of ru/en/pt.
  Audio: `assets/modules/my-portuguese/audio/<date>-<hash8>.mp3` plus `.peaks`, attached under the Portuguese
  section. Module record: `_system/modules/my-portuguese.json`.
- Model: `tasks.phrases` in `ai.json` (chosen by a comparison of local models). Portuguese is European only:
  each line is checked against a list of Brazilian forms, asked again once, and flagged in the note if it stays.
- Audio is made on the Studio (Chatterbox, language model unloaded meanwhile) and checked by transcribing it
  back; under 0.9 it is made again, up to 4 times, and the best clip is kept with its score in the job.
- Limits: editing a processed block makes a second note (blocks are identified by their text); a failed job is
  tried again at the next daily run, up to 3 times; names are transliterated as written.
- Questions: `#pt-ask` (or `#pt-ask-audio`) marks a question about Portuguese ("Таш бэйм? Как отвечать?").
  The answer goes to `projects/my-portuguese/<date>-ask-<hash8>.typ`, written in the question's language:
  `== Question`, `== Answer`, a `== Replies` table (Portuguese, pronunciation in the question's letters,
  meaning) and `== Use` with the reply to pick and a practice task. The note refers to its day, so the day page
  lists it under linked references. A reply with a Brazilian form asks once more; audio speaks the replies.

At the end of every run the worker attempts to write
`<vault>/_system/workers/<hostname>.json`:

```json
{
  "host": "desktop",
  "last_seen": "2026-10-14T12:00:00+00:00",
  "whisper_models": ["large-v3", "small"],
  "connections": {"studio": {"reachable": true, "loaded": ["ollama/ornith-1.5:35b"]}}
}
```

The filename uses a sanitized `socket.gethostname()`; `host` retains the
original hostname. `last_seen` is UTC. `whisper_models` lists directory names
found under `~/.cache/huggingface/hub/models--Systran--faster-whisper-*`,
with the cache prefix removed. Each configured connection is probed via
`GET <url>/models` with a 15-second socket timeout and a 30-second deadline. Entries marked `loaded: false`
are excluded; endpoints without a `loaded` flag list their returned model IDs.
A failed probe records `reachable: false` and an empty list.
Probe times and results are cached in `connection_probes` in the existing
local state file for five minutes; changing a connection URL triggers a fresh
probe. Heartbeat failures never fail job processing.
For tests, `run_once` accepts `hostname` and `clock` callables, and a
`probe(base, key)` callable returning the connection result. The existing
`now` argument also fixes the heartbeat time when supplied.

## Note format and preservation

Replace the contents of the existing `== Transcript` section, or append that
section if it is absent. An existing section ends at the next line starting
with `== `, or at end of file.

Write one line per segment, using the segment's start time:

```typst
== Transcript

- 00:00 First segment.
- 01:23 Next segment.
```

Each segment line is `- mm:ss text`: minutes range from 00 to 999 (at least two
digits), and seconds from 00 to 59 (exactly two digits). Keep segment text on
one line. Escape each literal `\`, `#`, `[`, `]`, `$`, `*`, `_`, and `@` in the
text by prefixing it with a backslash (a literal backslash becomes `\\`); backticks,
`<`, `>` and `~` are escaped the same way.

Never touch `== Comments` or any line outside the transcript section. Preserve
the file's existing header bytes exactly; do not regenerate or reformat the
note header, attachment, or other sections.

## Translation jobs

Path: `_system/jobs/translations/<sha1 of audio + "\n" + target>.json`.
The ID is the lowercase hexadecimal SHA-1 of the exact UTF-8 audio path,
a literal newline, and the target ISO language code, with no trailing newline.
There is one file per (audio, target) pair.

```json
{
  "audio": "audio/recording.wav",
  "note": "notes/recording.typ",
  "target": "ru",
  "source_lang": "en",
  "source_langs": ["en", "pt"],
  "requested_at": "2026-10-14T12:00:00Z",
  "status": "queued"
}
```

`audio` and `note` are vault-relative paths; `target` and `source_lang` are ISO
language codes. `source_lang` is the dominant language; `source_langs` lists
the transcript's languages and defaults to `[source_lang]` when missing.
Sweep jobs copy these from the transcription job's `lang` and `langs`.
A screenshot note's recognised text is translated with the same kind of job:
`note` is the note path and `"screenshot": true`. The sweep creates these by
itself only for screenshots dated in the last 7 days.

Translation jobs use the same `queued` → `processing` →
`done`/`failed` lifecycle, with optional `finished_at` and `error` fields.
On success the worker adds `finished_at`, records the model actually used in
`llm`, and removes any old `error`.
On failure it stores descriptive `error` text, preserving the other fields.

The worker reads `- mm:ss text` lines from the existing `== Transcript`
section, unescapes each backslash-prefixed character, and translates the texts.
A missing Transcript section fails the job without changing the note.
The translated section uses the same timestamps and Typst escaping:

```typst
== Translation ru

- 00:00 Первый сегмент.
- 01:23 Следующий сегмент.
```

The heading is exactly `== Translation <target>`. Replace that section if it
already exists; otherwise insert it immediately after the Transcript section,
before the next `== ` section, or append it at the end of the note. Preserve
Comments, Transcript, and every other existing line byte for byte.

Translations use an OpenAI-compatible chat endpoint via Python's standard
library; no extra translation dependency is needed:

| Environment variable | Meaning |
| --- | --- |
| `ANTHORUM_LLM_URL` | API base URL, including its API prefix, e.g. `http://localhost:1234/v1`. |
| `ANTHORUM_LLM_KEY` | API key sent as a Bearer token. |
| `ANTHORUM_LLM_MODEL` | Explicit chat model ID, used exactly as supplied; overrides automatic selection. |
| `ANTHORUM_LLM_PREFER` | Preferred chat model ID during automatic selection; overrides the settings profile, otherwise defaults to `ollama/ornith-1.5:35b`. |

Automatic selection first uses a loaded model whose ID exactly matches the
preferred ID, then a loaded model whose ID contains `ornith` (case-insensitive).
If neither is loaded, the worker resolves the preferred model's Studio reference
ID through `GET <root>/api/models/local` and sends `POST <root>/load` with
`model_path`, `max_seq_length: 65536` and `force_cancel_active: true`.
Here `<root>` is the base URL with its `/v1` suffix removed. It polls
`GET <base>/models` for up to 15 minutes until the preferred model is loaded.
Loading errors or timeout fail the job with an error naming the preferred model;
the worker never silently falls back to an unrelated loaded model such as Qwen.

Without a selected AI connection, unset URL/key values fall back individually to `providers.studio.baseUrl` and
`providers.studio.apiKey` in `~/.pi/agent/models.json`. A URL is required; a
keyless local endpoint is supported. The worker sends lines to
`<base>/chat/completions` in windows of 40, with a few earlier pairs as context.
The prompt lists `source_langs` as potentially mixed source languages and requires
segments already in the target language to be returned unchanged. The reply is a
JSON object of line id to translation. A failed window is split and retried line by
line; a line that still fails shows `[sem tradução]`.

The newer transcript pass (`tool/audio_v2.py`) also writes `== Summary`,
`== Scenes` and `== References` sections per language, keeps its working data in a
sidecar, and marks a doubtful line with `(?)` and a gap with `[—]`.

## Sync and failures

The job and note live under synced vault prefixes, so any machine with the
vault can run the worker. Read the audio from that same vault.

On any error, set `status: failed` with descriptive `error` text. Every claimed
job must finish as `done` or `failed`; never leave it in `processing` without
finishing. A claim older than 2 hours counts as abandoned and is taken over.
Re-requesting a queued or claimed (`processing`) job leaves it unchanged. A failed
job is queued again with a new `requested_at`; optional fields are not kept. A `done` transcript job is queued
again only by Re-process (also used when a transcript came back empty).

## Running the worker (macOS)

Testers use a package of its own instead, with Ollama only: [Local AI](modules/workers/local-ai.md).

`faster-whisper` 1.2.x breaks with `av` 19 (`open() got an unexpected keyword
argument 'metadata_errors'`); pin `av==17.0.1`:

```
uv run --with faster-whisper --with av==17.0.1 python tool/transcribe_worker.py \
  --vault <vault folder> --once --model small
```

Optional speaker diarization (no Hugging Face token required):

```
uv run --with faster-whisper --with av==17.0.1 --with speechbrain --with torchaudio \
  --with scikit-learn python tool/transcribe_worker.py \
  --vault <vault folder> --once --model small --diarize
```

Use these extra dependencies in the launchd command for diarization. Omit
`--diarize` to enable it only for transcript jobs containing `"diarize": true`.
Speaker labels come only from the older way of transcribing: the job also needs
`"engine": "v1"`.
The first use downloads the public `speechbrain/spkrec-ecapa-voxceleb` model
to the local cache. Embeddings use 16 kHz mono audio on CPU; segments shorter
than 1.5 seconds include neighbouring segments for embedding only. Average-linkage
agglomerative clustering uses cosine distance with a 0.35 threshold, without a
fixed speaker count. With two or more clusters, transcript lines use
`- MM:SS [S1] text`, with labels in order of first appearance. One speaker keeps
the original format. Labels are estimates: overlapping speakers or speaker
changes within a Whisper segment cannot be separated.

`transcribe_worker.py` queues and runs the jobs. Its parts are files beside it: `transcribe_model.py`
(the model client), `transcribe_speech.py`, `transcribe_translation.py`, `transcribe_screenshots.py`,
`transcribe_stages.py`, `transcribe_heartbeat.py` and `transcribe_files.py`. `install_worker.sh` copies
them all; a test fails when it misses one.

Run the worker tests with `uv run --with pytest --with faster-whisper
--with av==17.0.1 --with scikit-learn pytest tool/test_transcribe_worker.py -q`.
Clustering tests inject embeddings and never download a model; they skip when
scikit-learn is absent.

A launchd agent (`~/Library/LaunchAgents/org.anthorum.transcribe.plist`, every
60 s) runs this. On a new Mac: `tool/launchd/install.sh transcribe` writes the plist (over one that is there),
then `tool/install_worker.sh` copies the workers and starts the job. It logs to `~/Library/Logs/Anthorum/transcribe.log`.

The launchd jobs run the copy in `workers/` in the app folder (`~/Library/Application Support/org.anthorum.app/workers/`), not the repository: run `tool/install_worker.sh` after
changing worker code (transcribe and enrich; it copies the modules and reloads both jobs). The repository
lives under `~/Documents`, a folder macOS protects per program version, so after every `uv` upgrade a job
started from there blocked on a permission prompt, and hung when the screen was locked.
