# Local AI for testers (Ollama)

One zip that sets up AI on a tester's own computer, for three jobs: the text of screenshots, the words of recordings, and translations of both. It uses [Ollama](https://ollama.com) only; nothing is sent to another computer.

```
python3 tool/build_local_ai.py            # writes build/Anthorum-Local-AI.zip
```

The zip holds the starters for Mac and Windows, a `README.txt` for the tester, `local_ai.py` and the worker modules it uses (`transcribe_worker.py`, `audio_v2.py` and what they import). It holds no key, address or note of anyone.

## What the tester does

Double-click **Start on Mac** or **Start on Windows**. The first start:

1. gets `uv` (pinned, checked by its sum) into the package's own folder; it brings Python, so nothing else has to be installed;
2. asks which vault and which languages;
3. installs Ollama with its maker's installer, after a yes, when it is missing (0.33.3 or newer is needed for recordings);
4. downloads the models that fit the computer's memory;
5. writes this computer's settings.

Then it works while its window is open. **Remove** puts the settings back and offers to delete the models it downloaded.

| Memory | Pictures and translation | Recordings | Download |
|---|---|---|---|
| under 7.5 GB | refused | | |
| to 14 GB | `gemma4:e2b` | `gemma4:e2b` | 8 GB |
| 14 to 22 GB | `gemma4:e4b` | `gemma4:e2b` | 17 GB |
| from 22 GB | `gemma4:12b` | `gemma4:e2b` | 16 GB |

Measured on a Mac (M4 Pro, 24 GB) with clear computer voices: `gemma4:e2b` had 0 to 2% wrong words in English, Portuguese and Russian and 0 to 2% wrong letters in screenshots, at 2 to 3 seconds each. It translates well into English, fairly into Portuguese and poorly into Russian; `gemma4:12b` does all three well but drops facts when it listens, so it isn't used for recordings. `gemma4:e4b` was tried on a Windows PC with a strong graphics card only: it reads and translates well in all three languages. A computer without a graphics card has not been tried.

## What it reads and writes

- **Settings**: `_system/settings/ai.local.json` and `processing.local.json`, this computer's own copies, which never sync. The shared files stay as they are.
- **Screenshots**: a note of kind `screenshot` under `screenshots/` with a picture and no `== Text` gets `== Description` and `== Text`, and a title when its own is only a file name. A picture that fails three times is left alone. One from the last 7 days gets its translations by itself, an older one when asked for in the app.
- **Recordings**: the jobs of [audio-transcription.md](../../audio-transcription.md). A recording is cut in pieces of at most 25 seconds at its quietest moments, and silent pieces are left out: a model invents words for silence. The times of the lines are estimates inside a piece. There are no summaries, scenes or speaker labels.
- **Translations**: only into the languages chosen at the start. The scoring pass of the full worker is off, it is too slow on a small computer.
- **What phones sent**: pictures and recordings people sent over a live share ([sharing.md](../../sharing.md), Family AI) wait in `_system/drops/`. Each gets a note in `_system/drops-out/` with its text, or its words, and the chosen translations; then the file is deleted here. One that fails three times comes back as a note that says so. Point the program at a vault made for this, not at your own: `drop_worker.py` reads the same folder. While this computer or Ollama is off, files wait on it or are refused on the phone, which can send them again.
- A job begun when the window was closed is taken up at the next start. While Ollama does not answer, jobs wait.

Its own state is in `workers/` of the machine folder ([app-folders.md](../../app-folders.md)): `local-ai.json` and one state file per vault.

Don't run it beside `transcribe_worker.py` on the same vault: both take the same jobs.
