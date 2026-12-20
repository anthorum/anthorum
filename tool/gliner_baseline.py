"""Small-model arm: an off-the-shelf zero-shot NER model (GLiNER) against the
mentions the enrich worker's LLM extracted. Agreement, not accuracy: the LLM
output is the reference, nobody labelled the text.

  prepare --vault V --gold G.jsonl --out in.jsonl    (Mac; notes named in G)
  run in.jsonl out.jsonl                             (Studio, CPU; needs gliner)
  score in.jsonl out.jsonl [--gold G.jsonl]          (Mac)
  sheet in.jsonl out.jsonl spans.csv                 (Mac; one row per span to judge)
"""
import argparse
import csv
import json
import sys
import time
from pathlib import Path

LABELS = ["person", "place", "organization", "project", "event", "equipment", "topic"]
MODEL = "urchade/gliner_multi-v2.1"


def prepare(vault, gold, out):
    sys.path.insert(0, str(Path(__file__).parent))
    import enrich_worker as enrich
    import enrich_store
    vault = Path(vault)
    notes = dict.fromkeys(json.loads(line)["note"] for line in open(gold, encoding="utf-8") if line.strip())
    with open(out, "w", encoding="utf-8") as handle:
        for note in notes:
            mentions = enrich_store.read(vault, note)
            lines = enrich.body_lines((vault / note).read_text(encoding="utf-8"))
            handle.write(json.dumps({"note": note, "lines": lines, "llm": mentions["mentions"]},
                                    ensure_ascii=False) + "\n")
    print(f"{len(notes)} notes -> {out}")


def run(source, out):
    from gliner import GLiNER
    model = GLiNER.from_pretrained(MODEL)
    with open(out, "w", encoding="utf-8") as handle:
        for raw in open(source, encoding="utf-8"):
            row = json.loads(raw)
            started, found = time.time(), []
            for number, text in row["lines"]:
                # The model reads a few hundred tokens; long OCR lines go in pieces.
                for start in range(0, len(text), 800):
                    for entity in model.predict_entities(text[start:start + 800], LABELS, threshold=0.5):
                        found.append({"surface": entity["text"], "type": entity["label"], "line": number,
                                      "score": round(float(entity["score"]), 3)})
            handle.write(json.dumps({"note": row["note"], "seconds": round(time.time() - started, 3),
                                     "mentions": found}, ensure_ascii=False) + "\n")
            handle.flush()


def _same(a, b):
    a, b = a.casefold().strip(), b.casefold().strip()
    return bool(a and b) and (a in b or b in a)


def score(source, out, gold=None):
    small = {json.loads(line)["note"]: json.loads(line) for line in open(out, encoding="utf-8")}
    rows = [json.loads(line) for line in open(source, encoding="utf-8")]
    total = found = typed = extra = 0
    seconds = []
    for row in rows:
        got = small[row["note"]]
        seconds.append(got["seconds"])
        used = set()
        for mention in row["llm"]:
            total += 1
            hits = [(i, m) for i, m in enumerate(got["mentions"])
                    if m["line"] == mention["line"] and _same(m["surface"], mention["surface"])]
            if hits:
                found += 1
                used.update(i for i, _ in hits)
                typed += any(m["type"] == mention["type"] for _, m in hits)
        extra += len(got["mentions"]) - len(used)
    print(f"notes {len(rows)}; LLM mentions {total}; GLiNER found {found} ({found / total:.0%}); "
          f"same type {typed} ({typed / total:.0%}); GLiNER-only spans {extra}")
    seconds.sort()
    print(f"seconds per note on CPU: median {seconds[len(seconds) // 2]:.2f}, max {seconds[-1]:.2f}, "
          f"total {sum(seconds):.1f}")
    if gold:
        sampled = [json.loads(line) for line in open(gold, encoding="utf-8") if line.strip()]
        hit = sum(any(_same(m["surface"], g["surface"]) for m in small[g["note"]]["mentions"]) for g in sampled)
        linked = [g for g in sampled if g["entity"] not in (None, "none")]
        hit_linked = sum(any(_same(m["surface"], g["surface"]) for m in small[g["note"]]["mentions"]) for g in linked)
        print(f"gold rows {len(sampled)}: GLiNER found {hit}; of the {len(linked)} with a real entity: {hit_linked}")


def sheet(source, out, target):
    """Every span either model produced, for a person to mark real or not.
    `real` is pre-filled "yes" only where both models found the span."""
    small = {json.loads(line)["note"]: json.loads(line) for line in open(out, encoding="utf-8")}
    with open(target, "w", encoding="utf-8", newline="") as handle:
        writer = csv.writer(handle)
        writer.writerow(["real", "note", "line", "surface", "llm_type", "gliner_type", "gliner_score", "text"])
        for row in (json.loads(line) for line in open(source, encoding="utf-8")):
            text = dict(row["lines"])
            spans = small[row["note"]]["mentions"]
            used = set()
            for mention in row["llm"]:
                hits = [(i, m) for i, m in enumerate(spans)
                        if m["line"] == mention["line"] and _same(m["surface"], mention["surface"])]
                used.update(i for i, _ in hits)
                best = max((m for _, m in hits), key=lambda m: m["score"], default=None)
                writer.writerow(["yes" if best else "", row["note"], mention["line"], mention["surface"], mention["type"],
                                 best["type"] if best else "", best["score"] if best else "",
                                 text.get(mention["line"], "")[:200]])
            for i, m in enumerate(spans):
                if i not in used:
                    writer.writerow(["", row["note"], m["line"], m["surface"], "", m["type"], m["score"],
                                     text.get(m["line"], "")[:200]])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    p = commands.add_parser("prepare"); p.add_argument("--vault", required=True); p.add_argument("--gold", required=True); p.add_argument("--out", required=True)
    p = commands.add_parser("run"); p.add_argument("source"); p.add_argument("out")
    p = commands.add_parser("score"); p.add_argument("source"); p.add_argument("out"); p.add_argument("--gold")
    p = commands.add_parser("sheet"); p.add_argument("source"); p.add_argument("out"); p.add_argument("target")
    args = parser.parse_args()
    if args.command == "prepare":
        prepare(args.vault, args.gold, args.out)
    elif args.command == "run":
        run(args.source, args.out)
    elif args.command == "sheet":
        sheet(args.source, args.out, args.target)
    else:
        score(args.source, args.out, args.gold)
