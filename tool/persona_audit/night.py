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


font0 = subprocess.run(adb + ["shell", "settings", "get", "system", "font_scale"],
                       capture_output=True, text=True).stdout.strip() or "1.0"
end, rnd, summary = deadline(), 0, []
try:
    while True:
        rnd += 1
        for font in fonts:
            run(adb + ["shell", "settings", "put", "system", "font_scale", font])
            time.sleep(2)
            for p in personas:
                d = out / f"r{rnd}-f{font}" / p
                run(py + [str(ROOT / ".maestro/personas/adb_run.py"), serial, str(d), p])
                shots = sorted((d / "shots").glob("*.png"))
                (d / "audit_set.txt").write_text("".join(f"shots/{s.name}\n" for s in shots), encoding="utf-8")
                review = py + [str(ROOT / "tool/persona_audit/local_review.py"), str(d)]
                incomplete = sum(run(review + a).returncode != 0
                                 for a in [[lens] for lens in LENSES] + [["persona", p]])
                flows = json.loads((d / "flows-results.json").read_text()) if (d / "flows-results.json").exists() else []
                n = sum(len(json.loads(f.read_text(encoding="utf-8"))) for f in d.glob("findings-*.json"))
                summary.append(f"| {rnd} | {font} | {p} | "
                               f"{sum(r['result'] == 'pass' for r in flows)}/{len(flows)} | {n} | {incomplete}/{len(LENSES) + 1} |")
                (out / "night.md").write_text(
                    "# Persona night run\n\n| Round | Font | Persona | Journeys passed | Findings (raw) | Reviews incomplete |\n"
                    "|---|---|---|---|---|---|\n" + "\n".join(summary) + "\n", encoding="utf-8")
        if end is None or dt.datetime.now() >= end:
            break
finally:
    subprocess.run(adb + ["shell", "settings", "put", "system", "font_scale", font0])
    print(f"font scale restored to {font0}")
