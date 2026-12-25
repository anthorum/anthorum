#!/usr/bin/env python3
"""Persona fleet, layer 3 on a local model: the same lenses as dispatch.sh, sent to an
OpenAI-compatible server (Unsloth Studio, Ollama) instead of Codex. Nothing leaves the
machines, and there is no Codex quota, so it can run all night.

  uv run --no-project python tool/persona_audit/local_review.py <run-dir> <lens> [persona-id]

<lens> is a file in lenses/ or team/<role-id> for a team role (role_files.py, needs
pyyaml); with a persona id the persona file goes along as context. team/a+team/b+... reviews as
all those roles in one request per screen and writes findings-team-<id>.json for each.
ANTHORUM_LLM_PARALLEL (default 2) screens are sent at once.

<run-dir> as for dispatch.sh: audit_set.txt (screens/<name>.png per line) and
hierarchy/<name>.json from tool/app_audit/crawl.py. Each screen goes in as text: every
labelled or tappable element with its size and place in dp, plus the screenshot. The
default model, Qwen 4 35B-A3B, reads images (7/7 easy, 4.89/5 hard vision set at the 1-bit
quant, tool/championship/2026-12-11-qwen4-vision-speed.md on the Studio); --text-only (or
ANTHORUM_LLM_VISION=0) sends the element list alone, for a text model. --keep keeps the per-screen
checkpoint, so a later pass over a longer audit_set.txt only sends the new screens (night.py's
explorer reviews).

Server: ANTHORUM_LLM_URL (default http://localhost:8888/v1), model ANTHORUM_LLM_MODEL (default
unsloth/Qwen4-35B-A3B-GGUF:UD-IQ1_S if the server lists it, else any Qwen 4, else its first model), key ANTHORUM_LLM_KEY, else ANTHORUM_KEY_STUDIO, ~/.unsloth_key,
keys.json in the app folder (tool/app_paths.py) {"studio": ...}. DP_SCALE: pixels per dp (P30: 3).
ANTHORUM_LLM_URL=claude asks the owner's personal Claude on the Mac instead (the first worker in
docs/dev/workers.md; ANTHORUM_LLM_MODEL, default sonnet). It uploads the screens, so a run marked
PRIVATE is refused. At its limit the remaining screens stay open: the same command goes on later.
Writes <run-dir>/findings-<lens or persona-id>.json for tool/app_audit/merge.py. A screen whose
reply was cut off or unreadable is named on stderr and makes the exit code 1.
"""
import base64, hashlib, ipaddress, json, os, re, subprocess, sys, tempfile, threading, time
import urllib.parse, urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
sys.path.insert(0, str(Path(__file__).resolve().parent))
import role_files  # noqa: E402
import app_paths  # noqa: E402
import worker  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
LENSES = ROOT / "tool/persona_audit/lenses"
SCHEMA = ('{"criterion": "<ID from the lens file>", "screen": "<name>", "severity": 0-4, '
          '"evidence": "...", "screenshot": "screens/<name>.png", "measurement": "... or null", '
          '"recommendation": "..."}')


def key():
    for env in ("ANTHORUM_LLM_KEY", "ANTHORUM_KEY_STUDIO"):
        if os.environ.get(env):
            return os.environ[env]
    home = Path.home()
    if (home / ".unsloth_key").is_file():
        return (home / ".unsloth_key").read_text().strip()
    keys = app_paths.keys_path()
    if keys.is_file():
        return json.loads(keys.read_text()).get("studio", "")
    return ""


def call(url, payload, timeout=900):
    data = json.dumps(payload).encode() if payload else None
    req = urllib.request.Request(url, data=data, headers={
        "Content-Type": "application/json", "Authorization": f"Bearer {key()}"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read())


class AtLimit(Exception):
    """The account has no requests left for now."""


def claude_message(user):
    """The user part of a chat request as one stream-json line for `claude -p`."""
    content = []
    for block in [{"type": "text", "text": user}] if isinstance(user, str) else user:
        if block["type"] == "image_url":
            kind, data = re.match(r"data:([^;]+);base64,(.*)", block["image_url"]["url"], re.S).groups()
            block = {"type": "image", "source": {"type": "base64", "media_type": kind, "data": data}}
        content.append(block)
    return json.dumps({"type": "user", "message": {"role": "user", "content": content}}) + "\n"


def claude_answer(stdout, stderr=""):
    """The text of the result line; raises when Claude failed or is at its limit."""
    for line in stdout.splitlines():
        try:
            row = json.loads(line)
        except ValueError:
            continue
        if isinstance(row, dict) and row.get("type") == "result":
            text = str(row.get("result", ""))
            if not row.get("is_error"):
                return text
            raise (AtLimit if worker.LIMIT.search(text) else ValueError)(text[:300])
    text = (stdout + stderr).strip()[-300:]
    raise (AtLimit if worker.LIMIT.search(text) else ValueError)(text or "no answer")


def ask_claude(payload, timeout=600):
    """One screen to the owner's personal Claude: no tools, no project files, nothing saved."""
    system, user = (m["content"] for m in payload["messages"])
    env = {**worker.clean_env(), "CLAUDE_CONFIG_DIR": str(Path.home() / ".claude-personal")}
    with tempfile.TemporaryDirectory() as empty:
        run = subprocess.run(
            ["claude", "-p", "--model", payload["model"], "--system-prompt", system, "--tools", "",
             "--strict-mcp-config", "--setting-sources", "", "--disable-slash-commands", "--no-session-persistence",
             "--input-format", "stream-json", "--output-format", "stream-json", "--verbose"],
            input=claude_message(user), cwd=empty, env=env, capture_output=True, text=True, timeout=timeout)
    return claude_answer(run.stdout, run.stderr)


def screen_text(hierarchy: Path, scale: float) -> str:
    """Labelled or tappable elements, top to bottom, in dp."""
    rows = []

    def walk(n):
        a = n.get("attributes", {})
        m = re.match(r"\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]", a.get("bounds", ""))
        label = (a.get("text") or a.get("accessibilityText") or "").replace("\n", " / ")
        tap = a.get("clickable") == "true"
        if m and (label or tap):
            x1, y1, x2, y2 = (int(v) / scale for v in m.groups())
            if x2 > x1 and y2 > y1:
                flags = "".join(f for f, on in (("tap ", tap), ("selected ", a.get("selected") == "true"),
                                                ("checked ", a.get("checked") == "true"),
                                                ("disabled ", a.get("enabled") == "false")) if on)
                rows.append((y1, x1, f'{flags}{a.get("class", "").split(".")[-1]} "{label[:80]}" '
                                     f'at x{x1:.0f} y{y1:.0f}, {x2 - x1:.0f}x{y2 - y1:.0f} dp'))
        for c in n.get("children", []):
            walk(c)

    walk(json.loads(hierarchy.read_text(encoding="utf-8")))
    return "\n".join(r for _, _, r in sorted(rows))


SPECS = ROOT / "design/figcraft/specs"
TEXT_KEYS = ("v", "title", "sub", "label", "hint", "action", "cancel")
_specs = None


def _words(text: str) -> set:
    return {w for w in re.findall(r"[a-zà-ÿ]{3,}", text.lower())}


def spec_context(screen: str) -> str:
    """The FigCraft frame that best matches a screen's text, as a short summary: what the design
    says should be there. Without it Qwen 4 flags designed behaviour (suffix icons, rows scrolled
    out of view) as bugs (role round 2026-12-16). Empty when no frame shares enough words."""
    global _specs
    if _specs is None:
        _specs = []
        for f in sorted(SPECS.glob("*_light.json")):
            spec, texts, kinds = json.loads(f.read_text(encoding="utf-8")), [], set()

            def walk(n):
                if isinstance(n, dict):
                    if isinstance(n.get("t"), str):
                        kinds.add(n["t"])
                    texts.extend(n[k] for k in TEXT_KEYS if isinstance(n.get(k), str))
                    for v in n.values():
                        walk(v)
                elif isinstance(n, list):
                    for v in n:
                        walk(v)

            walk([spec.get(k) for k in ("top", "body", "overlay")])
            _specs.append((spec.get("name", f.stem), f.stem[:-6], texts, sorted(kinds), _words(" ".join(texts))))
    have = _words(screen)
    if not have:
        return ""
    best, score = None, 0.0
    for entry in _specs:
        if entry[4]:
            j = len(have & entry[4]) / len(have | entry[4])
            if j > score:
                best, score = entry, j
    if not best or score < float(os.environ.get("ANTHORUM_SPEC_MATCH", "0.3")):
        return ""
    name, frame, texts, kinds, _ = best
    return (f"\n\nDesign spec this screen most likely shows: FigCraft frame `{frame}` ({name}, "
            f"{score:.0%} word match). Designed texts: {'; '.join(dict.fromkeys(texts))[:1500]}. "
            f"Designed parts: {', '.join(kinds)}. What the spec designs on purpose (an icon at the end "
            "of a field, a row cut off by scrolling, a short label) is not a finding; report where the "
            "screen differs from the spec or breaks the lens.")


def team_guide(lens: str, persona: str | None) -> str:
    """A team role (team/<id>) as a lens: who they are and their checks."""
    import yaml  # night.py runs with pyyaml; plain lenses need no dependency
    role = yaml.safe_load(role_files.path(lens.split("/", 1)[1]).read_text(encoding="utf-8"))
    # one role list for phone and desktop: a check marked `only: desktop` (or phone) is left out
    # on the other (ANTHORUM_REVIEW_PLATFORM, default phone; desktop_round.py sets desktop)
    platform = os.environ.get("ANTHORUM_REVIEW_PLATFORM", "phone")
    rows = "\n".join(f"| {c['id']} | {c['check']} |" for c in role["checks"]
                     if c.get("only", platform) == platform)
    seen = f" You are looking at the screens of the persona `{persona}`." if persona else ""
    return (f"# Lens: {role['title']}\n\nYou are {role['who'].strip()}{seen}\n\n"
            f"| ID | Check |\n|---|---|\n{rows}\n")


DEVICE = "the Anthorum phone app, 360 dp wide"


def json_array(text: str):
    """The findings array; ValueError when the reply holds none, so it never counts as "no findings".
    A Windows path quoted from the screen arrives with single backslashes, which JSON refuses
    ("Invalid escape", desktop round 2026-12-17): lone backslashes are doubled and read again."""
    text = re.sub(r"<think>.*?</think>", "", text or "", flags=re.S)
    body = text[text.index("["): text.rindex("]") + 1]
    try:
        return json.loads(body)
    except json.JSONDecodeError:
        return json.loads(re.sub(r'\\(["\\/bfnrtu])|\\', lambda m: m.group(0) if m.group(1) else "\\\\", body))


def local(base):
    """This machine or one at home: a private address, or a name only the home network knows."""
    host = urllib.parse.urlsplit(base).hostname or ""
    if host and ("." not in host and ":" not in host or host.endswith(".local")):
        return True
    try:
        address = ipaddress.ip_address(host)
    except ValueError:
        return False
    # 100.64.0.0/10 is the owner's own network between devices (Tailscale)
    return address.is_loopback or address.is_private or address in ipaddress.ip_network("100.64.0.0/10")


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    vision = "--text-only" not in sys.argv and os.environ.get("ANTHORUM_LLM_VISION") != "0"
    run, lens = Path(args[0]), args[1]
    persona = args[2] if len(args) > 2 else None
    base = os.environ.get("ANTHORUM_LLM_URL", "http://localhost:8888/v1").rstrip("/")
    model = os.environ.get("ANTHORUM_LLM_MODEL")
    claude = base == "claude"
    if not local(base) and any((d / "PRIVATE").exists() for d in (run, run.parent)):
        sys.exit(f"{run} shows real notes: local reviewers only, not {base}")
    if claude:
        model = model or "sonnet"
    if not model:
        listed = [m["id"] for m in call(f"{base}/models", None, 60)["data"]]
        qwen4 = [m for m in listed if "qwen4" in m.lower()]
        # the tested 1-bit quant fits the 16 GB GPU; the bare name loads whichever quant is the default
        model = next((m for m in qwen4 if m.endswith("UD-IQ1_S")), (qwen4 or listed)[0])
    scale = float(os.environ.get("DP_SCALE", "3"))
    # what the reviewer is told it is looking at: desktop_round.py sets ANTHORUM_REVIEW_DEVICE, or a
    # desktop reviewer flags a wide window for not being a 360 dp phone (desktop round 2026-12-17)
    global DEVICE
    DEVICE = os.environ.get("ANTHORUM_REVIEW_DEVICE", "the Anthorum phone app, 360 dp wide")
    roles = lens.split("+")  # team/a+team/b: every role in one request per screen, split afterwards
    batch = len(roles) > 1
    if batch:
        import yaml
        owner = {c["id"].upper(): r.split("/", 1)[1] for r in roles
                 for c in yaml.safe_load(role_files.path(r.split("/", 1)[1]).read_text(encoding="utf-8"))["checks"]}
        guide = ("You review as several team members at once; each finding's criterion is the check ID of "
                 "the member who would raise it.\n\n" + "\n".join(team_guide(r, persona) for r in roles))
    else:
        guide = team_guide(lens, persona) if lens.startswith("team/") else \
            (LENSES / f"{lens}.md").read_text(encoding="utf-8")
    scale_text = (LENSES / "heuristics.md").read_text(encoding="utf-8").split("|")[0]
    who = ""
    if lens == "persona" or (lens.startswith("team/") and persona):
        who = "\nThe persona file:\n" + (ROOT / f"test/personas/{persona}.yaml").read_text(encoding="utf-8")
    screens = [l.strip() for l in (run / "audit_set.txt").read_text(encoding="utf-8").splitlines() if l.strip()]
    # checkpoint: one line per reviewed screen, so a crash or reboot resumes where it stopped
    tag = ("team-batch-" + hashlib.sha1(lens.encode()).hexdigest()[:8]) if batch else \
        (lens.replace('/', '-') if lens.startswith('team/') else persona or lens)
    part = run / f".partial-{tag}{'-' + persona if batch and persona else ''}.jsonl"
    done = {}
    if part.is_file():
        for line in part.read_text(encoding="utf-8").splitlines():
            try:
                row = json.loads(line)
                done[row["screen"]] = row["findings"]
            except (ValueError, KeyError):
                pass  # a line cut off by the crash: that screen is reviewed again
    findings, failed, started = [], [], time.time()
    limit = threading.Event()  # at the account's limit: leave the remaining screens for the next run
    lock = threading.Lock()

    def review(shot):  # one screen per request: small prompts suit a local model
        name = Path(shot).stem
        hier = run / "hierarchy" / f"{name}.json"
        if not hier.is_file():
            return
        if name in done:
            with lock:
                findings.extend(done[name])
            return
        elements = screen_text(hier, scale)
        spec = "" if os.environ.get("ANTHORUM_REVIEW_SPEC") == "0" else spec_context(" ".join(re.findall(r'"([^"]*)"', elements)))
        user = [{"type": "text", "text":
                 f"Screen `{name}` of {DEVICE}. Elements, top to bottom:\n"
                 f"{elements}{spec}\n\nReturn ONLY a JSON array of findings for this screen "
                 f"(empty array if none), each: {SCHEMA}\nReport only real violations with severity >= 1. "
                 "Sizes and labels are measured; colours are unknown unless an image is attached."}]
        png = run / shot
        if vision and png.is_file():
            user.append({"type": "image_url", "image_url": {
                "url": "data:image/png;base64," + base64.b64encode(png.read_bytes()).decode()}})
        payload = {"model": model, "temperature": 0.2, "max_tokens": 4000 * (2 if batch else 1),
                   # thinking can spend the whole budget and leave an empty answer
                   "enable_thinking": False, "chat_template_kwargs": {"enable_thinking": False}, "messages": [
            {"role": "system", "content": f"You are a UX/UI auditor. Lens:\n{guide}\n{scale_text}{who}\n"
                                          "Your findings are hypotheses for a person to confirm."},
            {"role": "user", "content": user if vision else user[0]["text"]}]}
        if ":11434" in base:
            payload["reasoning_effort"] = "none"  # Ollama's switch; it ignores chat_template_kwargs
        try:
            if claude:
                if limit.is_set():
                    raise AtLimit("Claude is at its limit")
                found = json_array(ask_claude(payload))
            else:
                choice = call(f"{base}/chat/completions", payload)["choices"][0]
                if choice.get("finish_reason") == "length":
                    raise ValueError("reply cut off at max_tokens")
                found = json_array(choice["message"].get("content"))
        except Exception as error:  # a slow or failed screen must not end a night run
            if isinstance(error, AtLimit):
                limit.set()
            print(f"{name}: NOT REVIEWED: {error}", file=sys.stderr)
            with lock:
                failed.append(name)
            return
        found = [f for f in found if isinstance(f, dict) and str(f.get("severity", 1)) != "0"]
        for f in found:
            f.setdefault("screen", name)
            f.setdefault("screenshot", shot)
        with lock:
            findings.extend(found)
            with part.open("a", encoding="utf-8") as cp:
                cp.write(json.dumps({"screen": name, "findings": found}, ensure_ascii=False) + "\n")
                cp.flush()
                os.fsync(cp.fileno())
            print(f"{lens}{'/' + persona if persona else ''} {name}: {len(findings)} so far", flush=True)

    # ANTHORUM_LLM_PARALLEL screens at once: the GPU serves a few requests side by side
    with ThreadPoolExecutor(max(1, int(os.environ.get("ANTHORUM_LLM_PARALLEL", "2")))) as pool:
        list(pool.map(review, screens))
    if batch:  # one findings file per role, as if each had run alone: triage reads them the same way
        per = {r.split("/", 1)[1]: [] for r in roles}
        for f in findings:
            # a criterion that is no role's check ID goes to the first role rather than being lost
            per.get(owner.get(str(f.get("criterion", "")).upper()), per[roles[0].split("/", 1)[1]]).append(f)
        for rid, items in per.items():
            (run / f"findings-team-{rid}.json").write_text(json.dumps(items, indent=1, ensure_ascii=False),
                                                         encoding="utf-8")
        print(f"wrote findings-team-<role>.json for {len(per)} roles ({len(findings)} findings, {model}, "
              f"{time.time() - started:.0f} s)")
        if not failed and "--keep" not in sys.argv:
            part.unlink(missing_ok=True)
        if failed:
            sys.exit(f"{len(failed)} of {len(screens)} screens not reviewed: {', '.join(failed)}")
        return
    name = lens.replace("/", "-") if lens.startswith("team/") else persona or lens
    out = run / f"findings-{name}.json"
    out.write_text(json.dumps(findings, indent=1, ensure_ascii=False), encoding="utf-8")
    print(f"wrote {out} ({len(findings)} findings, {model}, {time.time() - started:.0f} s)")
    if not failed and "--keep" not in sys.argv:  # --keep: a later pass over more screens reuses it
        part.unlink(missing_ok=True)
    if failed:
        sys.exit(f"{len(failed)} of {len(screens)} screens not reviewed: {', '.join(failed)}")


if __name__ == "__main__":
    main()
