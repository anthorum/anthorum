"""The model client of the workers: which connection a task uses, its key, and a chat with a local server (Unsloth
Studio, Ollama) or a subscription client."""

from contextlib import contextmanager
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import tempfile
import time
from urllib.request import Request, urlopen

import app_paths
import transcribe_files as files

KEYS_PATH = app_paths.keys_path()
LLM_DEADLINE = 900
PROBE_DEADLINE = 30


@contextmanager
def deadline(seconds):
    """Raise TimeoutError after a wall-clock limit, even when a socket never times out.

    Uses SIGALRM, so it only works on the main thread (the worker's CLI). Windows has no SIGALRM: there the
    requests' own socket timeouts are the only limit.
    """
    if not hasattr(signal, "SIGALRM"):
        yield
        return

    def expire(signum, frame):
        raise TimeoutError(f"No answer within {seconds} s")

    previous = signal.signal(signal.SIGALRM, expire)
    signal.setitimer(signal.ITIMER_REAL, seconds)
    try:
        yield
    finally:
        signal.setitimer(signal.ITIMER_REAL, 0)
        signal.signal(signal.SIGALRM, previous)


LLM_CONTEXT = 65536  # the long prompts (context pass, translation batches) overflow Studio's 8k default


def _load(base, request, model):
    """Load `model` at LLM_CONTEXT and wait until Studio lists it loaded. Raises ValueError on failure."""
    root = base.rstrip("/").rsplit("/v1", 1)[0]
    local = request(root + "/api/models/local")["models"]
    reference = next((entry["id"] for entry in local if entry.get("model_id") == model), model)
    result = request(base.rstrip("/") + "/load",
                     {"model_path": reference, "max_seq_length": LLM_CONTEXT, "force_cancel_active": True})
    if result.get("error") or result.get("success") is False:
        raise ValueError(f"Studio rejected load: {result}")
    deadline = time.monotonic() + 15 * 60
    while time.monotonic() < deadline:
        if any(entry["id"] == model and entry.get("loaded") is True for entry in request("/models")["data"]):
            return
        time.sleep(min(5, max(0, deadline - time.monotonic())))
    raise ValueError("not loaded after 15 minutes")


def ensure_context(base, request, model):
    """Loads `model` at LLM_CONTEXT when Studio lists it unloaded or at its native context, which is its default
    load. Studio falls back to that load after idle; a long prompt then gets an empty reply."""
    entry = next((entry for entry in request("/models")["data"] if entry.get("id") == model), None)
    native = entry.get("native_context_length") if entry else None
    if entry and (entry.get("loaded") is False or (native is not None and entry.get("context_length") == native)):
        _load(base, request, model)


def ensure_model(base, key, prefer, request):
    """Select Ornith or load the preferred model using the authenticated request."""
    try:
        loaded = [entry["id"] for entry in request("/models")["data"] if entry.get("loaded") is True]
        if prefer in loaded:
            return prefer
        ornith = next((model for model in loaded if "ornith" in model.lower()), None)
        if ornith:
            return ornith
        _load(base, request, prefer)
        return prefer
    except Exception as error:
        raise ValueError(f"Could not load preferred translation model {prefer}: {error}") from error


def task_connections(settings, task):
    """The task's connection entries in the order to try: `priority` (A, B, C ...), else `connection`,
    else [None] = the default endpoint. An unknown id raises."""
    known = {entry["id"]: entry for entry in settings.get("connections", [])}
    ids = task.get("priority") or ([task["connection"]] if task.get("connection") else [])
    for identifier in ids:
        if identifier not in known:
            raise ValueError(f"Unknown translation connection: {identifier}")
    return [known[identifier] for identifier in ids] or [None]


def translate_connection(settings):
    """The translate task's first connection entry, or None for the default endpoint."""
    return task_connections(settings, settings.get("tasks", {}).get("translate", {}))[0]


# Subscription clients as connections (`kind`): the prompt goes in on stdin, the reply lands in $OUT.
CLI = {
    "codex-cli": 'codex exec --skip-git-repo-check --ephemeral -s read-only -o "$OUT" - >/dev/null',
    "claude-cli": 'claude -p --tools "" --no-session-persistence > "$OUT"',
}


def cli_chat(kind, messages, seconds=LLM_DEADLINE):
    """Reply text from a subscription client. It runs in an empty folder (nothing to read there) through a
    login shell, because launchd gives the worker no PATH to the clients."""
    with tempfile.TemporaryDirectory() as folder:
        out = Path(folder) / "reply.txt"
        done = subprocess.run(["/bin/bash", "-lc", CLI[kind]], cwd=folder, env={**os.environ, "OUT": str(out)},
                              input="\n\n".join(message["content"] for message in messages),
                              capture_output=True, text=True, timeout=seconds)
        reply = out.read_text(encoding="utf-8").strip() if out.exists() else ""
    if done.returncode or not reply:
        raise ValueError(f"{kind}: {(done.stderr or done.stdout).strip()[-200:] or 'empty reply'}")
    return re.sub(r"\A```\w*\n|\n```\Z", "", reply)


def llm_chat(settings, *, max_tokens=3000, thinking=False, seconds=LLM_DEADLINE):
    """(model, chat) for the translate task. With a `priority` list the chat asks the first connection and moves
    to the next when one fails; a connection that could not start is not tried again by this chat. The task's
    model belongs to the first connection; a later one uses its own `model` (connection entry), else chooses."""
    task = settings.get("tasks", {}).get("translate", {})
    order = task_connections(settings, task)

    def build(index):
        connection = order[index]
        if connection and connection.get("kind") in CLI:
            return connection["kind"], lambda messages, json_mode=False: cli_chat(connection["kind"], messages, seconds)
        own = settings if index == 0 else {**settings, "tasks": {**settings["tasks"], "translate": {
            **{key: value for key, value in task.items() if key != "model"},
            **({"model": connection["model"]} if connection and connection.get("model") else {})}}}
        return _server_chat(own, connection, max_tokens=max_tokens, thinking=thinking, seconds=seconds)

    if len(order) == 1:
        return build(0)
    built = {}

    def chat(messages, json_mode=False):
        errors = []
        for index, connection in enumerate(order):
            try:
                if index not in built:
                    built[index] = None
                    built[index] = build(index)[1]
                if built[index] is not None:
                    return built[index](messages, json_mode)
            except Exception as error:
                errors.append(f"{connection['id']}: {str(error)[:200]}")
        raise ValueError("; ".join(errors) or "no connection could start")

    return task.get("model") or order[0]["id"], chat


def _server_chat(settings, connection, *, max_tokens=3000, thinking=False, seconds=LLM_DEADLINE):
    """(model, chat) for one OpenAI-compatible connection: model choice and request deadlines.

    chat(messages, json_mode=False) returns the reply text; thinking is off unless `thinking` is set, and each
    request is cut after `seconds`. json_mode asks Studio for a JSON object as well as the prompt. The caller
    asks for JSON in the prompt and parses it. The Stage 5 context pass uses a larger max_tokens; the review
    pass's retranslation uses thinking and 300 s.

    Before the first request the model is checked for Studio's default load and reloaded at LLM_CONTEXT
    (ensure_context), once per llm_chat call, so each LLM stage of a job starts with the long context.
    """
    task = settings.get("tasks", {}).get("translate", {})
    base, key = connection_credentials(connection)
    if not base:
        raise ValueError("Set ANTHORUM_LLM_URL or configure provider studio in ~/.pi/agent/models.json")

    def request(route, payload=None):
        headers = {"Content-Type": "application/json"}
        if key:
            headers["Authorization"] = f"Bearer {key}"
        data = json.dumps(payload).encode("utf-8") if payload is not None else None
        url = route if route.startswith(("http://", "https://")) else base.rstrip("/") + route
        request = Request(url, data=data, headers=headers)
        with deadline(seconds), urlopen(request, timeout=900 if route.endswith("/load") else 300) as response:
            return json.load(response)

    model = os.environ.get("ANTHORUM_LLM_MODEL") or task.get("model")
    if not model:
        model = ensure_model(base, key, os.environ.get("ANTHORUM_LLM_PREFER") or
                             ("ollama/ornith-1.5:9b" if task.get("quality") == "fast"
                              else "ollama/ornith-1.5:35b"),
                             request)
    try:
        ensure_context(base, request, model)
    except Exception as error:
        raise ValueError(f"Could not load {model} at {LLM_CONTEXT}: {error}") from error

    def complete(messages, json_mode):
        # Thinking off and 10 lines per request: with reasoning on, 40 theatre
        # lines ran past the 120 s timeout (2026-10-31), same as the enrich worker.
        payload = {
            "model": model,
            "temperature": 0,
            "max_tokens": max_tokens,
            "chat_template_kwargs": {"enable_thinking": thinking},
            "messages": messages,
        }
        if not thinking:
            payload["reasoning_effort"] = "none"  # Ollama's switch; it ignores chat_template_kwargs
        if json_mode:
            payload["response_format"] = {"type": "json_object"}
        return request("/chat/completions", payload)["choices"][0]["message"]["content"] or ""

    def chat(messages, json_mode=False):
        reply = complete(messages, json_mode)
        if not reply.strip():
            # Studio answers an empty reply once a prompt outgrows the context the model loaded with.
            # A default load is caught before the stage (ensure_context); this reloads at LLM_CONTEXT, retries once.
            try:
                _load(base, request, model)
            except Exception as error:
                raise ValueError(f"Could not reload {model} at {LLM_CONTEXT} after an empty reply: {error}") from error
            reply = complete(messages, json_mode)
        if not reply.strip():
            raise ValueError(f"LLM {model} returned an empty reply{_context_note(request, model)}")
        return reply.strip()

    return model, chat


def _context_note(request, model):
    """' (max_context_length N)' when Studio lists the model with one, else ''. Only runs on an empty reply."""
    try:
        context = next((entry.get("max_context_length") for entry in request("/models")["data"]
                        if entry.get("id") == model), None)
    except Exception:  # the note is diagnostics; never mask the empty-reply error
        return ""
    return f" (max_context_length {context})" if context is not None else ""


def _reply_object(reply):
    """A model reply parsed as a JSON object; a fenced block is unwrapped. Anything else raises ValueError."""
    if reply.startswith("```"):
        reply = re.sub(r"^```[^\n]*\n", "", reply)
        reply = re.sub(r"\s*```$", "", reply)
    result = json.loads(reply)
    if not isinstance(result, dict):
        raise ValueError("Translation reply must be a JSON object keyed by line id")
    return result


def connection_credentials(connection=None):
    provider_id = connection["id"] if connection else "studio"
    providers = files._read_json(Path.home() / ".pi/agent/models.json").get("providers", {})
    provider = providers.get(provider_id, {}) if isinstance(providers, dict) else {}
    provider = provider if isinstance(provider, dict) else {}
    base = connection["url"] if connection else (
        os.environ.get("ANTHORUM_LLM_URL") or provider.get("baseUrl"))
    key = os.environ.get("ANTHORUM_LLM_KEY")
    if connection and not key:
        env_name = "ANTHORUM_KEY_" + re.sub(r"[^A-Z0-9]", "_", provider_id.upper())
        key = os.environ.get(env_name)
        if not key:
            local_key = files._read_json(KEYS_PATH).get(provider_id)
            key = local_key if isinstance(local_key, str) else None
    return base, key or provider.get("apiKey")


def probe_connection(base, key):
    headers = {"Authorization": f"Bearer {key}"} if key else {}
    request = Request(base.rstrip("/") + "/models", headers=headers)
    with deadline(PROBE_DEADLINE), urlopen(request, timeout=15) as response:
        entries = json.load(response)["data"]
    ids = [entry for entry in entries if isinstance(entry.get("id"), str)]
    return {"reachable": True,
            "loaded": [e["id"] for e in ids if e.get("loaded", True) is True],
            "available": [e["id"] for e in ids]}


def _llm_configured(settings):
    """Whether the translate task has an LLM endpoint. An unknown connection counts as none: its job reports it."""
    try:
        return bool(connection_credentials(translate_connection(settings))[0])
    except ValueError:
        return False


def studio_root(base):
    """Studio API root from a connection URL, which ends in /v1 for the OpenAI-style routes."""
    return base.rstrip("/").rsplit("/v1", 1)[0]


def _redacted(error, key):
    return str(error).replace(key, "[redacted]") if key else str(error)
