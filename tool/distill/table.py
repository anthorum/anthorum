"""Print the learning-curve table from <app folder>/dev/gold/distill/results.jsonl (numbers only)."""
import json, re
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import app_paths  # noqa: E402
text = (app_paths.dev_dir("gold") / "distill/results.jsonl").read_text()
print("model | n | train_s | held recall | precision | valid json | invented/day | check recall | check precision | s/day (Studio, bs1)")
dec, pos = json.JSONDecoder(), 0
while (pos := text.find("{", pos)) >= 0:
    d, pos = dec.raw_decode(text, pos); h, c = d["heldout"], d["check"]
    print(d["model"].split("/")[-1], d["n"], d["train_s"], h["recall"], h["precision"], h["valid_json"], h["invented_per_day"],
          c["recall"], c["precision"], d["single_s_per_day"], sep=" | ")
