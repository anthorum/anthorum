#!/usr/bin/env python3
"""Frames-first role round: the team reviews every framed screen without a phone (owner,
2026-12-21: 66 of 77 role checks don't need a device; the phone keeps only a short smoke test).

  python3 tool/persona_audit/frames_round.py <out-dir> [--skip render,review] [--lenses accessibility,...]

1. render: the frame tests (test/design, one per FigCraft frame, light and dark) render the REAL
   widgets of each framed screen; with REVIEW_DUMP_DIR set, screen_compare.dart writes each screen's
   texts and tappable areas (local_review's hierarchy format) and the exact accessibility checks
   (Flutter androidTapTargetGuideline and labeledTapTargetGuideline) to a11y.jsonl. No model is needed for those.
2. review: the local model (Qwen 4 or Gemma, ANTHORUM_LLM_URL/MODEL) reviews every rendered screen
   with the lens roles whose checks don't need a device; local_review adds the matching FigCraft
   spec beside each screen, so designed behaviour is not reported.
3. triage.py ranks everything into <out-dir>/triage.md.

The widget-test font is wider than the phone's, so a small overflow is a lead, not a fact.
Device-only roles (explorer, chaos monkey, cold start, sync tester, persona journeys) stay with
night.py / desktop_round.py as the pre-release smoke test.
"""
import json, os, shutil, subprocess, sys
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[2]
args = [a for i, a in enumerate(sys.argv[1:], 1) if not a.startswith("--") and not sys.argv[i - 1].startswith("--")]
out = Path(args[0]).resolve()
opt = lambda name, default: sys.argv[sys.argv.index(name) + 1] if name in sys.argv else default
skip = set(opt("--skip", "").split(","))
run_dir = out / "explore"  # triage.py reads <night>/explore/findings-*.json
hier = run_dir / "hierarchy"
py = [sys.executable]

if "render" not in skip:
    shutil.rmtree(hier, ignore_errors=True)
    hier.mkdir(parents=True)
    flutter = shutil.which("flutter") or "flutter"
    # failures are the frame tests' own business (CI): the dumps of the screens that rendered still count
    subprocess.run([flutter, "test", "test/design"], cwd=ROOT, env=dict(os.environ, REVIEW_DUMP_DIR=str(hier)))
    a11y = hier / "a11y.jsonl"
    rows = [json.loads(l) for l in a11y.read_text(encoding="utf-8").splitlines()] if a11y.is_file() else []
    findings = [{"criterion": "A11Y-TAP" if r["check"] == "tap-target" else "A11Y-LABEL", "severity": 2,
                 "screen": r["screen"], "problem": f"{r['element']}: {r.get('size', 'no accessible name')}",
                 "fix": "48x48 dp touch area (Flutter androidTapTargetGuideline)" if r["check"] == "tap-target" else "add a tooltip or semantic label"}
                for r in rows]
    (run_dir / "findings-team-a11y_exact.json").write_text(json.dumps(findings, indent=1, ensure_ascii=False),
                                                           encoding="utf-8")
    screens = sorted(p.stem for p in hier.glob("*.json"))
    # local_review reads hierarchy/<stem>.json for each listed name; there is no screenshot (text-only)
    (run_dir / "audit_set.txt").write_text("".join(f"hierarchy/{s}.png\n" for s in screens), encoding="utf-8")
    print(f"rendered {len(screens)} framed screens, {len(findings)} exact accessibility findings")

if "review" not in skip:
    roles = [yaml.safe_load(f.read_text(encoding="utf-8")) for f in sorted((ROOT / "test/personas/team").glob("*.yaml"))]
    lens_roles = [f"team/{r['id']}" for r in roles if r["run"] == "lens"]
    batches = ["+".join(lens_roles[i:i + 4]) for i in range(0, len(lens_roles), 4)]
    env = dict(os.environ, DP_SCALE="1", ANTHORUM_LLM_VISION="0", ANTHORUM_REVIEW_PLATFORM="phone",
               ANTHORUM_REVIEW_DEVICE=(
                   "the Anthorum app rendered in a widget test of its FigCraft frame (360 dp wide phone "
                   "screen unless the bounds say otherwise; the test font is wider than the real one, so "
                   "a small overflow is only a lead; tap-target size and icon names are already checked "
                   "exactly, don't report them"))
    for lens in [l for l in opt("--lenses", "design-system,heuristics").split(",") if l] + batches:
        subprocess.run(py + [str(ROOT / "tool/persona_audit/local_review.py"), str(run_dir), lens, "--keep"],
                       cwd=ROOT, env=env)

subprocess.run(py + [str(ROOT / "tool/persona_audit/triage.py"), str(out)], cwd=ROOT)
print(f"frames round: {out / 'triage.md'}")
