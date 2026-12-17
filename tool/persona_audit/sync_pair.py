#!/usr/bin/env python3
"""Two-device sync tester (test/personas/team/sync_tester.yaml) on one Windows PC: two test copies
of the desktop app (ANTHORUM_INSTANCE fleet-a and fleet-b, each with its own app folder and a
fresh copy of the made-up seed vault) pair through Settings > Devices like a person would (Show a
code, Copy code, paste it on the other, Pair), then a note is written, edited and deleted in one
vault's folder and the tester times how long the other copy takes to show the change.

  uv run --no-project --with pywinauto --with pillow python tool/persona_audit/sync_pair.py \
      <Anthorum.exe> <out-dir> [--wait 120]

Never touches the real app (own lock, keychain prefix and folders: tool/app_audit/desktop.py).
Writes <out-dir>/sync/: sync.md (steps, times), states/*.png (both windows at each step),
findings-team-sync_tester.json (triage format), and <out-dir>/r1-sync.json (summary for triage.py).
"""
import json, re, shutil, sys, time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tool/app_audit"))
import desktop  # noqa: E402

exe, out = sys.argv[1], Path(sys.argv[2]).resolve()
wait = float(sys.argv[sys.argv.index("--wait") + 1]) if "--wait" in sys.argv else 120.0
sync = out / "sync"
(sync / "states").mkdir(parents=True, exist_ok=True)
EXTENSIONS = ["olt", "scan", "news", "family", "research", "ai", "dev"]
steps, findings = [], []


def fresh(name):
    home, vault = sync / name / "home", sync / name / "vault"
    shutil.rmtree(sync / name, ignore_errors=True)
    home.mkdir(parents=True)
    shutil.copytree(ROOT / "test/personas/seed", vault)
    (vault / "_system/settings").mkdir(parents=True, exist_ok=True)
    (vault / "_system/settings/extensions.json").write_text(
        json.dumps({"enabled": {e: False for e in EXTENSIONS}, "inferred": 1}), encoding="utf-8")
    return str(home), vault


def note(step, ok, detail="", seconds=None, check=None, severity=3):
    steps.append({"step": step, "ok": ok, "detail": detail, "seconds": seconds})
    print(f"sync: {'ok ' if ok else 'BAD'} {step} {detail}", flush=True)
    if not ok and check:
        screen = "sync_" + re.sub(r"\W+", "_", step.lower())
        findings.append({"criterion": check, "screen": screen,
                         "severity": severity, "evidence": detail, "screenshot": None,
                         "measurement": None if seconds is None else f"{seconds:.0f} s",
                         "recommendation": ""})


def shot(copy, name):
    try:
        (sync / "states" / f"{name}_{copy.instance}.png").write_bytes(copy.screenshot())
    except Exception:  # noqa: BLE001
        pass


def press(copy, pattern, clickable=True):
    for label, x, y, click, _ in copy.labels():
        if re.search(pattern, label, re.I) and (click or not clickable):
            copy.tap(x, y)
            time.sleep(1.0)
            return label
    return None


def reach_pairing(copy):
    """From the start screen to Settings > Devices: press what a person would look for."""
    tried = set()
    for _ in range(12):
        labels = copy.labels()
        if any(re.fullmatch(r"show a code", l, re.I) for l, *_ in labels):
            return True
        for pattern in (r"^devices$", r"^devices\b", r"^paired devices\b", r"^sync( and devices)?$",
                        r"^sync\b", r"set up sync", r"^settings$", r"settings", r"^more\b"):
            hit = next(((l, x, y) for l, x, y, c, _ in labels if c and re.search(pattern, l, re.I)
                        and (pattern, l) not in tried), None)
            if hit:
                tried.add((pattern, hit[0]))
                copy.tap(hit[1], hit[2])
                time.sleep(1.2)
                break
        else:
            copy.back()
            time.sleep(0.8)
    return False


def until(test, seconds):
    t = time.time()
    while time.time() - t < seconds:
        if test():
            return time.time() - t
        time.sleep(1)
    return None


home_a, vault_a = fresh("fleet-a")
home_b, vault_b = fresh("fleet-b")
a = desktop.TestCopy(exe, home_a, str(vault_a), size=(900, 760), instance="fleet-a", origin=(20, 20))
b = desktop.TestCopy(exe, home_b, str(vault_b), size=(900, 760), instance="fleet-b", origin=(940, 20))
try:
    a.launch()
    b.launch()
    time.sleep(4)
    for c in (a, b):
        ok = reach_pairing(c)
        note(f"{c.instance} finds Pair a device", ok, "" if ok else "Show a code not reached from the start screen",
             check="SY-FIND", severity=3)
        shot(c, "01_devices")
    if not all(s["ok"] for s in steps):
        raise SystemExit("pairing page not reached")
    press(a, r"^show a code$")
    time.sleep(2)
    from pywinauto import clipboard
    press(a, r"^copy code$")
    time.sleep(0.5)
    code = (clipboard.GetData() or "").strip()
    shot(a, "02_code")
    note("A shows and copies a code", bool(code), f"{len(code)} characters" if code else "no code on the clipboard",
         check="SY-PAIR")
    field = next(((x, y) for l, x, y, c, cls in b.labels() if cls.endswith("EditText")
                  and re.search(r"code from the other device", l, re.I)), None)
    if not (code and field):
        note("B has the code field", bool(field), "", check="SY-PAIR")
        raise SystemExit("cannot pair")
    # Windows reports the field and the "Pair a device" heading above it as one element, whose middle
    # is not the field: click just above the Pair button, where the field is
    pair = next(((x, y) for l, x, y, c, _ in b.labels() if re.fullmatch(r"pair", l, re.I)), None)
    b.tap(*((pair[0] + 40, pair[1] - 47) if pair else field))
    b.type_text(code)
    shot(b, "02b_code_typed")
    t0 = time.time()
    press(b, r"^pair$")
    paired = until(lambda: any(re.search(r"paired with|not synced yet|synced ", l, re.I)
                               for l, *_ in b.labels()), 60)
    shot(b, "03_paired")
    note("B pairs with A", paired is not None, "" if paired else "no 'Paired with' or device row in 60 s",
         seconds=paired, check="SY-PAIR")
    if paired is None:
        raise SystemExit("not paired")
    note("pairing time", True, f"{time.time() - t0:.0f} s from Pair to a device row")

    stamp = time.strftime("%H%M%S")
    name = f"notes/sync-check-{stamp}.typ"
    (vault_a / name).write_text(f"= Sync check {stamp}\n\nWritten on A.\n", encoding="utf-8")
    took = until(lambda: (vault_b / name).is_file(), wait)
    note("new note A -> B", took is not None, name if took else f"not on B after {wait:.0f} s", took,
         check="SY-NEW")
    if took is not None:
        (vault_b / name).write_text(f"= Sync check {stamp}\n\nWritten on A.\nEdited on B.\n", encoding="utf-8")
        took = until(lambda: "Edited on B" in (vault_a / name).read_text(encoding="utf-8"), wait)
        note("edit B -> A", took is not None, "" if took else f"edit not on A after {wait:.0f} s", took,
             check="SY-EDIT")
        (vault_a / name).unlink()
        took = until(lambda: not (vault_b / name).exists(), wait)
        note("delete A -> B", took is not None, "" if took else f"still on B after {wait:.0f} s", took,
             check="SY-DELETE", severity=2)
    for c in (a, b):
        shot(c, "04_after")
        crash = c.crash_lines()
        note(f"{c.instance} still running", not crash, "; ".join(crash), check="SY-CRASH", severity=4)
except SystemExit as error:
    note("stopped", False, str(error))
finally:
    a.stop()
    b.stop()

ok = sum(s["ok"] for s in steps)
lines = ["# Two-device sync tester (two desktop test copies on this PC)\n",
         f"{ok}/{len(steps)} steps passed. Each copy has its own app folder and made-up vault.\n",
         "| Step | Result | Seconds | Detail |", "|---|---|---|---|"]
lines += [f"| {s['step']} | {'ok' if s['ok'] else 'FAILED'} | "
          f"{'' if s['seconds'] is None else round(s['seconds'])} | {s['detail']} |" for s in steps]
(sync / "sync.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
(sync / "findings-team-sync_tester.json").write_text(json.dumps(findings, indent=1), encoding="utf-8")
explore = out / "explore"
explore.mkdir(exist_ok=True)
shutil.copyfile(sync / "findings-team-sync_tester.json", explore / "findings-team-sync_tester.json")
(out / "r1-sync.json").write_text(json.dumps({"summary": f"{ok}/{len(steps)} sync steps passed (sync/sync.md)"}),
                                  encoding="utf-8")
print(f"sync: {ok}/{len(steps)} steps passed")
