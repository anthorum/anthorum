#!/usr/bin/env python3
"""Feature-map flow check: did the explorer reach what a person expects to do with each feature?

Every flow in test/features/*.yaml names the label a person looks for (`expect`). The feature map
test checks that label in the FigCraft frames; this script checks it on the REAL screens the
explorer reached (states/*.json in an explore folder, phone or desktop). A flow whose label no
state shows is either a flow the explorer never reached or one the real app lacks: a hypothesis
for Qwen 4 triage and a person, not a verdict.

  python tool/persona_audit/flows.py <explore-dir> [<out-dir>] [--feature devices,vaults]

Writes <out-dir>/flows.md (reached / not seen per feature) and findings-team-flows.json (one
finding per flow not seen, triage format). <out-dir> defaults to the explore folder, where triage.py reads explorer findings.
Labels in the maps use made-up values ("Synced 1 h ago"); digits and the vault name are matched
loosely, so "Synced 3 min ago" does not count but "Synced 4 h ago" does.
"""
import json, re, sys
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[2]
args = [a for i, a in enumerate(sys.argv[1:], 1) if not a.startswith("--") and sys.argv[i - 1] != "--feature"]
explore = Path(args[0]).resolve()
out = Path(args[1]).resolve() if len(args) > 1 else explore
only = set(sys.argv[sys.argv.index("--feature") + 1].split(",")) if "--feature" in sys.argv else None


def norm(text: str) -> str:
    return re.sub(r"\s+", " ", re.sub(r"\d+", "#", text.lower())).strip(" .·:")


def texts(node, found):
    a = node.get("attributes", {})
    for k in ("text", "accessibilityText"):
        if a.get(k):
            found.update(norm(part) for part in [a[k], *a[k].split("\n")] if part.strip())
    for c in node.get("children", []):
        texts(c, found)
    return found


seen = {}  # label -> first state that shows it
for f in sorted((explore / "states").glob("*.json")):
    try:
        for label in texts(json.loads(f.read_text(encoding="utf-8")), set()):
            seen.setdefault(label, f.stem)
    except ValueError:
        pass
coverage = explore / "coverage.json"
if coverage.is_file():  # what a page showed later than in its first capture (after a tap, a scroll)
    for label in json.loads(coverage.read_text(encoding="utf-8")).get("seen_labels", []):
        seen.setdefault(label, "a later look")
labels = list(seen)
if not labels:
    sys.exit(f"no explorer states in {explore / 'states'}")


def find(expect: str):
    want = norm(expect)
    for label in labels:  # the label itself, or inside a longer one ("Add device" in "+ Add device")
        if want == label or (len(want) > 3 and want in label):
            return seen[label]
    # "Add device to Journal": the seed vault has another name, so the start must match
    head = want.rsplit(" to ", 1)[0] if want.startswith("add device to ") or want.startswith("Add device to ") else None
    return next((seen[l] for l in labels if head and l.startswith(head)), None)


rows, findings, reached, total, broken = [], [], 0, 0, 0
for path in sorted(p for p in (ROOT / "test/features").glob("*.yaml") if p.stem != "index"):
    feature = yaml.safe_load(path.read_text(encoding="utf-8"))
    if only and feature["id"] not in only:
        continue
    rows.append(f"\n## {feature['title']}\n\n| Flow | Expect | Result |\n|---|---|---|")
    for flow in feature.get("flows", []):
        expect = flow.get("expect")
        if not expect:
            continue
        total += 1
        state = find(str(expect))
        reached += bool(state)
        rows.append(f"| {flow['id']} ({flow.get('verb', '')}) | {expect} | {'seen in ' + state if state else 'NOT SEEN'} |")
        broken += not state and flow.get("verb") in ("empty", "error")
        if not state:
            findings.append({"criterion": flow["id"], "severity": 1, "screen": feature["id"],
                             "problem": f"{feature['title']}: no reached screen shows \"{expect}\" "
                                        f"({flow.get('verb', '')}: {flow.get('why', '')})",
                             "fix": "check whether the explorer reached frames "
                                    f"{', '.join(flow.get('on', []))}, or the real app lacks it"})

(out / "flows.md").write_text(
    f"# Feature-map flows on real screens\n\n{reached} of {total} flows seen in "
    f"{len(list((explore / 'states').glob('*.json')))} explorer states ({explore}).\n"
    f"{broken} of the others are empty or error states: pressing buttons in a filled, healthy vault cannot show them.\n"
    "NOT SEEN = not reached by the explorer or missing in the app: check before filing.\n"
    + "\n".join(rows) + "\n", encoding="utf-8")
(out / "findings-team-flows.json").write_text(json.dumps(findings, indent=1, ensure_ascii=False),
                                              encoding="utf-8")
print(f"flows: {reached}/{total} seen -> {out / 'flows.md'}")
