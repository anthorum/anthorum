"""Speech to text of the first kind (v1): Whisper on this computer or on Studio, with speakers. audio_v2.py uses its
decoding and its memory guard."""

import functools
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from urllib.request import Request

import transcribe_model as client

STUDIO_DEADLINE = 600  # seconds per chunk request, wall clock
MAC_FALLBACK_MIN_FREE = 4 * 1024**3
LOCAL_MODEL_CAP = "large-v3-turbo"  # the largest Whisper model this Mac runs (int8 ~1.6 GB), whatever the settings say
# Ordered by size; a name not listed here counts as the largest.
WHISPER_SIZES = ("tiny", "base", "small", "medium", "large-v3-turbo", "large-v2", "large-v3", "large")


def offline_first(load):
    """Load from the local Hugging Face cache, online only when it is missing.

    Even with the model on disk, a plain load asks the hub for updates; when
    the network dropped mid-request that call hung for 8 hours with no
    timeout, and the job behind it never finished.
    """
    import huggingface_hub.constants as hub

    previous, hub.HF_HUB_OFFLINE = hub.HF_HUB_OFFLINE, True
    try:
        return load()
    except Exception:
        hub.HF_HUB_OFFLINE = previous
        return load()
    finally:
        hub.HF_HUB_OFFLINE = previous


def speaker_embedder():
    import torch
    from speechbrain.inference.speaker import EncoderClassifier

    encoder = offline_first(lambda: EncoderClassifier.from_hparams(
        source="speechbrain/spkrec-ecapa-voxceleb",
        savedir=str(Path.home() / ".cache/tylog/spkrec-ecapa-voxceleb"),
        run_opts={"device": "cpu"}))

    def embed(samples):
        with torch.inference_mode():
            return encoder.encode_batch(torch.from_numpy(samples).unsqueeze(0)).flatten().numpy()
    return embed


def diarize_segments(samples, segments, embed=None, distance_threshold=0.35):
    """Return original timestamps/text, adding speakers only for multiple clusters."""
    import numpy as np
    from sklearn.cluster import AgglomerativeClustering

    result = [(segment.start, segment.text.strip()) for segment in segments]
    if len(segments) < 2:
        return result
    embed = embed or speaker_embedder()
    clips = [samples[int(s.start * 16000):int(s.end * 16000)] for s in segments]
    embeddings = []
    for index in range(len(segments)):
        left = right = index
        size = len(clips[index])
        # Neighbouring segments supply context only for the embedding, never the text.
        while size < 1.5 * 16000 and (left > 0 or right < len(clips) - 1):
            if right < len(clips) - 1:
                right += 1
                size += len(clips[right])
            else:
                left -= 1
                size += len(clips[left])
        embeddings.append(embed(np.concatenate(clips[left:right + 1])))
    embeddings = np.asarray(embeddings)
    if not np.isfinite(embeddings).all() or (np.linalg.norm(embeddings, axis=1) == 0).any():
        raise ValueError("Invalid speaker embedding (non-finite or zero)")
    clusters = AgglomerativeClustering(
        n_clusters=None, metric="cosine", linkage="average",
        distance_threshold=distance_threshold).fit_predict(embeddings)
    labels = {}
    for cluster in clusters:
        if cluster not in labels:
            labels[cluster] = f"S{len(labels) + 1}"
    if len(labels) < 2:
        return result
    return [(start, text, labels[cluster]) for (start, text), cluster in zip(result, clusters)]


def decode_nonempty(audio, decode_audio):
    """16 kHz samples; PyAV returns 0 s for some raw .aac, so retry via ffmpeg."""
    samples = decode_audio(str(audio), sampling_rate=16000)
    if getattr(samples, "size", 1):
        return samples
    ffmpeg = shutil.which("ffmpeg") or "/opt/homebrew/bin/ffmpeg"  # launchd PATH is minimal
    with tempfile.TemporaryDirectory() as tmp:
        wav = Path(tmp) / "audio.wav"
        try:
            subprocess.run([ffmpeg, "-v", "error", "-i", str(audio), "-ar", "16000", "-ac", "1", str(wav)],
                           check=True, timeout=600)
            samples = decode_audio(str(wav), sampling_rate=16000)
        except (OSError, subprocess.SubprocessError):
            pass
    if not getattr(samples, "size", 1):
        raise ValueError("Audio decoded to 0 seconds (unreadable file?)")
    return samples


def _free_memory_bytes():
    """Bytes a new model could use: MemAvailable on Linux, vm_stat's free, inactive and
    speculative pages on a Mac; None where neither can be read (Windows).

    Inactive and speculative pages are reclaimable. "Pages free" alone would
    refuse almost every run, since macOS keeps it near zero by design.
    """
    if sys.platform.startswith("linux"):
        try:
            found = re.search(r"^MemAvailable:\s+(\d+) kB", Path("/proc/meminfo").read_text(), re.M)
        except OSError:
            return None
        return int(found[1]) * 1024 if found else None
    try:
        output = subprocess.run(["vm_stat"], capture_output=True, text=True, check=True,
                                timeout=10).stdout
    except (OSError, subprocess.SubprocessError):
        return None
    page = re.search(r"page size of (\d+) bytes", output)
    if not page:
        return None
    counts = {name: int(count) for name, count in re.findall(
        r"^(Pages (?:free|inactive|speculative)):\s+(\d+)\.", output, re.MULTILINE)}
    return sum(counts.values()) * int(page[1])


def mac_fallback_allowed(free_bytes=None):
    """True only with at least 4 GiB available; unknown memory counts as not allowed."""
    if free_bytes is None:
        free_bytes = _free_memory_bytes()
    return free_bytes is not None and free_bytes >= MAC_FALLBACK_MIN_FREE


def fallback_refusal(studio_failed):
    why = "free memory cannot be read on this computer" if _free_memory_bytes() is None else "low memory"
    return ("Studio unreachable; " if studio_failed else "") + f"Mac fallback refused ({why})"


def min_model(model, cap):
    """The smaller of two Whisper names; a name not in WHISPER_SIZES counts as the largest."""
    def rank(name):
        return WHISPER_SIZES.index(name) if name in WHISPER_SIZES else len(WHISPER_SIZES)

    return cap if rank(model) > rank(cap) else model


@functools.lru_cache(maxsize=None)
def lower_priority():
    """Run the Mac fallback at nice 19. os.nice adds to the current value, so only once per process."""
    os.nice(19)


def transcribe_local(audio, model, lang=None, *, diarize=False, studio_failed=False):
    """Every local transcription on this Mac: refused under low memory, capped at LOCAL_MODEL_CAP, niced."""
    if not mac_fallback_allowed():
        raise RuntimeError(fallback_refusal(studio_failed))
    lower_priority()
    options = {"diarize": True} if diarize else {}
    return transcribe(audio, model=min_model(model, LOCAL_MODEL_CAP), lang=lang, **options)


def transcribe(audio, model="small", lang=None, *, diarize=False):
    from faster_whisper import WhisperModel, decode_audio

    name = model
    # int8 on the CPU: the default turned large-v3 into float32 (6.6 GB) on a
    # Mac without fast float16, and under memory pressure macOS paged it out
    # until a 3.5-minute note sat "stuck" at 2% CPU. int8 is ~1.6 GB and faster.
    options = {"device": "cpu", "compute_type": "int8"}
    try:
        model = WhisperModel(name, local_files_only=True, **options)
    except OSError:  # not downloaded yet (LocalEntryNotFoundError)
        model = WhisperModel(name, **options)
    samples = decode_nonempty(audio, decode_audio)
    segments, info = model.transcribe(samples, language=lang or None,
                                      **({"multilingual": True} if not lang else {}))
    segments = list(segments)
    languages = [lang] if lang else [info.language]
    if not lang:
        try:
            windows = {}
            for segment in segments:
                window = int(segment.start // 30)
                windows[window] = windows.get(window, 0) + segment.end - segment.start
            weights = {}
            for window, duration in windows.items():
                detected, _, _ = model.detect_language(
                    audio=samples[window * 30 * 16000:(window + 1) * 30 * 16000])
                weights[detected] = weights.get(detected, 0) + duration
            total = sum(windows.values())
            languages += [language for language in sorted(weights, key=weights.get, reverse=True)
                          if language != info.language and weights[language] >= 0.15 * total]
        except Exception:
            languages = [info.language]
    if diarize:
        result = diarize_segments(samples, segments)
    else:
        result = [(segment.start, segment.text.strip()) for segment in segments]
    return result, info.language, languages


def transcribe_studio(audio, base, key, lang=None, model="unsloth/whisper-large-v3-turbo",
                      chunk_seconds=30, post=None):
    """Chunked Studio transcription; post accepts a Request and timeout like urlopen."""
    post = post or client.urlopen
    ffmpeg = shutil.which("ffmpeg") or "/opt/homebrew/bin/ffmpeg"
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run([ffmpeg, "-v", "error", "-i", str(audio), "-f", "segment",
                        "-segment_time", str(chunk_seconds), "-ac", "1", "-ar", "16000",
                        str(Path(tmp) / "out%05d.wav")], check=True, timeout=600)
        chunks = sorted(Path(tmp).glob("out*.wav"))
        if not chunks:
            raise ValueError("Audio split into no chunks")
        if not lang:
            from faster_whisper import WhisperModel, decode_audio

            detector = WhisperModel("tiny", device="cpu", compute_type="int8")
            lang, _, _ = detector.detect_language(
                audio=decode_nonempty(audio, decode_audio)[:30 * 16000])
        boundary = os.urandom(16).hex()
        headers = {"Content-Type": f"multipart/form-data; boundary={boundary}"}
        if key:
            headers["Authorization"] = f"Bearer {key}"
        fields = {"model": model, "response_format": "json", "language": lang}
        segments = []
        for index, chunk in enumerate(chunks):
            parts = [f'--{boundary}\r\nContent-Disposition: form-data; name="{name}"\r\n\r\n{value}\r\n'.encode("utf-8")
                     for name, value in fields.items()]
            parts += [f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="{chunk.name}"\r\n'
                      'Content-Type: audio/wav\r\n\r\n'.encode("utf-8"),
                      chunk.read_bytes(), f"\r\n--{boundary}--\r\n".encode("utf-8")]
            request = Request(base.rstrip("/") + "/audio/transcriptions",
                              data=b"".join(parts), headers=headers)
            with client.deadline(STUDIO_DEADLINE), post(request, timeout=120) as response:
                text = json.load(response)["text"].strip()
            if text:
                segments.append((index * chunk_seconds, text))
    return segments, lang, [lang]


def resolve_whisper_model(settings, cli_model=None):
    task = settings.get("tasks", {}).get("transcribe", {})
    return cli_model or task.get("model") or {
        "fast": "small", "balanced": "large-v3-turbo", "best": "large-v3"
    }.get(task.get("quality"), "large-v3")
