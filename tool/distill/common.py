"""Shared bits of the enrich-distillation pilot (docs/plans/activity-plan.md, D0-D3). No note text lives in this repo."""
import json, os, re, sys, unicodedata
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import app_paths  # noqa: E402

DATA = Path(os.environ.get("DISTILL_DATA", app_paths.dev_dir("gold") / "distill"))
SYSTEM = ('You read one day of a personal journal and list what it mentions. Reply with JSON only: '
          '{"mentions":[{"surface":str,"type":"person|place|organization|project|event|topic|equipment",'
          '"line":int,"hints":[str]}],"keywords":[str]}. surface is copied exactly from that line; '
          'line is the number before the text. Only real named things, no pronouns, dates or generic nouns.')


def fold(text):
    return "".join(c for c in unicodedata.normalize("NFKD", text.casefold()) if not unicodedata.combining(c))


def matches(a, b):
    a, b = fold(a.strip()), fold(b.strip())
    return bool(a and b) and (a in b or b in a)


def target(mentions, keywords):
    """The training answer: Ornith's validated mentions, no entity ids."""
    return json.dumps({"mentions": [{k: m[k] for k in ("surface", "type", "line", "hints")} for m in mentions],
                       "keywords": keywords}, ensure_ascii=False, separators=(",", ":"))


def score(gold, reply, lines):
    """gold: Ornith mentions; reply: raw model text; lines: {number: text}.
    Returns found/gold counts, kept/valid/invented/matched model-mention counts, valid_json flag.
    Invented = surface not inside its numbered line (the worker's own reply check drops these)."""
    out = {"gold": len(gold), "found": 0, "kept": 0, "invented": 0, "matched": 0, "valid_json": False}
    text = reply.strip()
    text = re.sub(r"^```[^\n]*\n|\s*```$", "", text)
    try:
        value = json.loads(text)
        items = [i for i in value.get("mentions") or [] if isinstance(i, dict)]
        out["valid_json"] = isinstance(value, dict)
    except (ValueError, AttributeError):
        return out
    kept = []
    for item in items:
        surface, line = item.get("surface"), item.get("line")
        if not isinstance(surface, str) or not surface.strip() or not isinstance(line, int):
            out["invented"] += 1
            continue
        pattern = r"(?<![^\W_])" + re.escape(fold(surface.strip())) + r"(?![^\W_])"
        if line not in lines or not re.search(pattern, fold(lines[line])):
            out["invented"] += 1
        else:
            kept.append(surface)
    out["kept"] = len(kept)
    out["found"] = sum(any(matches(g["surface"], k) for k in kept) for g in gold)
    out["matched"] = sum(any(matches(g["surface"], k) for g in gold) for k in kept)
    return out
