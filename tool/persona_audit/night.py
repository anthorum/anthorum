#!/usr/bin/env python3
"""Persona fleet overnight: play every persona's journeys on a phone or emulator in a matrix of
font sizes, then review the screens with a local model (local_review.py). No Codex, nothing
leaves the machines.

  uv run --no-project --with pyyaml python tool/persona_audit/night.py <adb-serial> <out-dir> \
      [--until HH:MM] [--fonts 1.0,1.5] [--personas mama,student_light,student_full]

Each round = every font x every persona; rounds repeat until --until (local time; default one
round). The phone's font scale is restored at the end, also after Ctrl-C. Only the .profiletest
app is touched (adb_run.py refuses otherwise). Use the made-up seed vault
(test/personas/seed/README.md) unless the reviewer runs on this machine only.
Resumable: run the same command again after a crash or reboot and it carries on (finished steps are
skipped, a half-done review resumes at the next screen); night_task.ps1 does that on Windows.
Output: <out-dir>/r<round>-f<font>/<persona>/ with shots/, hierarchy/, flows-results.json,
findings-*.json; <out-dir>/night.md sums up journey results and finding counts per round.
"""
import datetime as dt, json, os, subprocess, sys, time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LENSES = ["heuristics", "ux-laws", "visual-design", "design-system", "flows-states", "accessibility"]


def opt(name, default):
    return sys.argv[sys.argv.index(name) + 1] if name in sys.argv else default


serial, out = sys.argv[1], Path(sys.argv[2]).resolve()
until = opt("--until", None)
fonts = opt("--fonts", "1.0,1.5").split(",")
personas = opt("--personas", "mama,student_light,student_full").split(",")
adb = [os.environ.get("ADB", "adb"), "-s", serial]
py = [sys.executable]


def run(cmd, **kw):
    print("+", " ".join(map(str, cmd)), flush=True)
    return subprocess.run(cmd, cwd=ROOT, **kw)


def deadline():
    if not until:
        return None
    h, m = map(int, until.split(":"))
    now = dt.datetime.now()
    end = now.replace(hour=h, minute=m, second=0, microsecond=0)
    return end if end > now else end + dt.timedelta(days=1)


def done(d: Path, step: str) -> bool:
    return (d / ".done" / step).is_file()


def mark(d: Path, step: str):
    (d / ".done").mkdir(parents=True, exist_ok=True)
    (d / ".done" / step).write_text(dt.datetime.now().isoformat(), encoding="utf-8")


def row(rnd, font, p, d):
    flows = json.loads((d / "flows-results.json").read_text()) if (d / "flows-results.json").exists() else []
    n = sum(len(json.loads(f.read_text(encoding="utf-8"))) for f in d.glob("findings-*.json"))
    reviewed = sum(done(d, s) for s in [*LENSES, "persona"])
    return (f"| {rnd} | {font} | {p} | {sum(r['result'] == 'pass' for r in flows)}/{len(flows)} | {n} | "
            f"{reviewed}/{len(LENSES) + 1} |")


def write_summary():
    rows = []
    for rd in sorted(out.glob("r*-f*"), key=lambda x: (int(x.name[1:].split("-")[0]), x.name)):
        rnd, font = rd.name[1:].split("-f")
        rows += [row(rnd, font, p, rd / p) for p in personas if (rd / p).is_dir()]
    (out / "night.md").write_text(
        "# Persona night run\n\n| Round | Font | Persona | Journeys passed | Findings (raw) | Reviews done |\n"
        "|---|---|---|---|---|---|\n" + "\n".join(rows) + "\n", encoding="utf-8")


# Resumable: a crash, bluescreen or reboot reruns this same command (night_task.ps1 does it). Finished
# steps are marked in <run>/.done/, a half-reviewed lens resumes per screen (local_review.py
# checkpoint), and state.json keeps the night's end time and the phone's original font scale.
out.mkdir(parents=True, exist_ok=True)
state_file = out / "state.json"
state = json.loads(state_file.read_text(encoding="utf-8")) if state_file.is_file() else {}
if "font0" not in state:
    state["font0"] = subprocess.run(adb + ["shell", "settings", "get", "system", "font_scale"],
                                    capture_output=True, text=True).stdout.strip() or "1.0"
if "end" not in state:
    end0 = deadline()
    state["end"] = end0.isoformat() if end0 else None
state_file.write_text(json.dumps(state, indent=1), encoding="utf-8")
end = dt.datetime.fromisoformat(state["end"]) if state["end"] else None


def late():
    return end is not None and dt.datetime.now() >= end


rounds = [int(x.name[1:].split("-")[0]) for x in out.glob("r*-f*")]
rnd = max(rounds) if rounds else 1  # resume the last round: its finished steps are skipped
failures = 0
try:
    while True:
        for font in fonts:
            for p in personas:
                d = out / f"r{rnd}-f{font}" / p
                if all(done(d, s) for s in ["journeys", *LENSES, "persona"]):
                    continue
                if rnd > 1 and late():  # round 1 always finishes; later ones stop at the end time
                    break
                if not done(d, "journeys"):
                    run(adb + ["shell", "settings", "put", "system", "font_scale", font])
                    time.sleep(2)
                    if run(py + [str(ROOT / ".maestro/personas/adb_run.py"), serial, str(d), p]).returncode:
                        failures += 1  # phone not ready or app not in front: the next start tries again
                        continue
                    shots = sorted((d / "shots").glob("*.png"))
                    (d / "audit_set.txt").write_text("".join(f"shots/{s.name}\n" for s in shots),
                                                     encoding="utf-8")
                    mark(d, "journeys")
                review = py + [str(ROOT / "tool/persona_audit/local_review.py"), str(d)]
                for step, a in [(lens, [lens]) for lens in LENSES] + [("persona", ["persona", p])]:
                    if not done(d, step):
                        if run(review + a).returncode == 0:
                            mark(d, step)
                        else:
                            failures += 1
                write_summary()
        if late() or end is None:
            break
        rnd += 1
finally:
    subprocess.run(adb + ["shell", "settings", "put", "system", "font_scale", state["font0"]])
    print(f"font scale restored to {state['font0']}")
    write_summary()
# non-zero tells night_task.ps1 to start again; the steps that failed are retried, the rest skipped
sys.exit(1 if failures and not late() else 0)
