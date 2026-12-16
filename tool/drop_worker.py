"""Family AI (decision 0059, TypstSeq AIP.6): reads screenshots that family
members sent over a live share and writes one note per screenshot for them.

Screenshots wait in the owner's vault under `_system/drops/<share>/<recipient>/`
(the owner's device stored them; vault sync brought them here). Each one is
sent to the owner's own screenshots server (`tasks.screenshots` in
`_system/settings/ai.json`: connection and model), and the note goes to
`_system/drops-out/<share>/<recipient>/<name>.typ`, which the owner's device
serves back to that recipient. Nothing is written among the owner's notes.

Keys come from this machine only: ANTHORUM_KEY_<CONNECTION ID> or
keys.json in the app folder (tool/app_paths.py), as the other workers. Standard library only.

    uv run python tool/drop_worker.py --vault ~/Nextcloud/TyLogVault [--watch]
"""

import argparse
import base64
import json
import os
from pathlib import Path

import app_paths
import re
import sys
import time
from urllib.request import Request, urlopen

DROPS = "_system/drops"
DROPS_OUT = "_system/drops-out"
IMAGES = {".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg",
          ".webp": "image/webp", ".heic": "image/heic"}
KEYS_PATH = app_paths.keys_path()
PROMPT = (
    "This is a screenshot from a family member's phone. Write a short title "
    "(at most 8 words) on the first line, then a blank line, then all the "
    "readable text in the screenshot in its original language, then one "
    "sentence saying what the screenshot shows. Plain text only."
)


def _read_json(path):
    try:
        value = json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    return value if isinstance(value, dict) else {}


def screenshots_connection(vault):
    """(connection entry, model) for tasks.screenshots, from ai.local.json
    when this device keeps its own. Raises ValueError when none is set."""
    settings_dir = Path(vault) / "_system/settings"
    local = settings_dir / "ai.local.json"
    settings = _read_json(local if local.exists() else settings_dir / "ai.json")
    task = (settings.get("tasks") or {}).get("screenshots") or {}
    wanted = task.get("connection")
    for entry in settings.get("connections") or []:
        if isinstance(entry, dict) and entry.get("id") == wanted and entry.get("url"):
            return entry, task.get("model")
    raise ValueError("Set a server for Screenshots in Settings > AI first")


def connection_key(connection):
    name = "ANTHORUM_KEY_" + re.sub(r"[^A-Z0-9]", "_", connection["id"].upper())
    key = os.environ.get(name) or _read_json(KEYS_PATH).get(connection["id"])
    return key if isinstance(key, str) and key else None


def pending(vault):
    """Screenshots with no note yet: (image path, note path)."""
    root = Path(vault) / DROPS
    out = Path(vault) / DROPS_OUT
    found = []
    if not root.is_dir():
        return found
    for image in sorted(root.glob("*/*/*")):
        if image.suffix.lower() not in IMAGES or image.name.startswith("."):
            continue
        share, recipient = image.parent.parent.name, image.parent.name
        note = out / share / recipient / (image.stem + ".typ")
        if not note.exists():
            found.append((image, note))
    return found


def ask(connection, model, image, key=None, seconds=300):
    """The server's reply for one screenshot (OpenAI-compatible chat)."""
    data = base64.b64encode(image.read_bytes()).decode("ascii")
    payload = {
        "model": model or "default",
        "max_tokens": 1500,
        "messages": [{"role": "user", "content": [
            {"type": "text", "text": PROMPT},
            {"type": "image_url", "image_url": {
                "url": f"data:{IMAGES[image.suffix.lower()]};base64,{data}"}},
        ]}],
    }
    headers = {"Content-Type": "application/json"}
    if key:
        headers["Authorization"] = f"Bearer {key}"
    request = Request(connection["url"].rstrip("/") + "/chat/completions",
                      data=json.dumps(payload).encode("utf-8"), headers=headers)
    with urlopen(request, timeout=seconds) as response:
        reply = json.load(response)
    return reply["choices"][0]["message"]["content"].strip()


def _typst_string(text):
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def _typst_body(text):
    # Markup characters stay literal: every line is plain text.
    return re.sub(r"([\\#$*_`<>@=\[\]~/-])", r"\\\1", text)


def note_text(image, reply, now):
    """A screenshot note (kind screenshot) for the recipient's own space."""
    lines = reply.splitlines()
    title = (lines[0].strip() if lines else "") or image.stem
    body = "\n".join(lines[1:]).strip() or reply
    stem = re.sub(r"[^a-z0-9-]+", "-", image.stem.lower()).strip("-") or "shot"
    return (
        '#import "/_system/tylog.typ" as tylog\n\n'
        "#show: tylog.note.with(\n"
        f"  id: {_typst_string('drop-' + stem)},\n"
        f"  title: {_typst_string(title[:120])},\n"
        '  kind: "screenshot",\n'
        f"  date: {_typst_string(now.strftime('%Y-%m-%d'))},\n"
        '  tags: ("screenshot", ),\n'
        "  aliases: (),\n"
        "  project: none,\n"
        f"  properties: (\"source\": {_typst_string(image.name)}, ),\n"
        ")\n\n"
        + "\n\n".join(_typst_body(part) for part in body.split("\n\n"))
        + "\n"
    )


def run_once(vault, chat=ask, now=None, log=print):
    """Reads every waiting screenshot; returns how many notes it wrote. A
    screenshot that fails stays waiting for the next run."""
    waiting = pending(vault)
    if not waiting:
        return 0
    connection, model = screenshots_connection(vault)
    key = connection_key(connection)
    written = 0
    for image, note in waiting:
        try:
            reply = chat(connection, model, image, key=key)
        except Exception as error:  # noqa: BLE001 - next run retries
            log(f"{image.name}: {str(error)[:200]}")
            continue
        note.parent.mkdir(parents=True, exist_ok=True)
        stamp = now or time.gmtime()
        note.write_text(note_text(image, reply, _Stamp(stamp)), encoding="utf-8")
        written += 1
        log(f"{image.parent.parent.name}/{image.parent.name}/{image.name}: note written")
    return written


class _Stamp:
    def __init__(self, struct):
        self.struct = struct

    def strftime(self, fmt):
        return time.strftime(fmt, self.struct)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--vault", required=True)
    parser.add_argument("--watch", action="store_true", help="check every minute")
    args = parser.parse_args(argv)
    while True:
        try:
            run_once(args.vault)
        except ValueError as error:
            print(error, file=sys.stderr)
            if not args.watch:
                return 1
        if not args.watch:
            return 0
        time.sleep(60)


if __name__ == "__main__":
    sys.exit(main())
