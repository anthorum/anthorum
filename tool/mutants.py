#!/usr/bin/env python3
"""Plants one fault at a time in the code that locks, sends, deletes or
repairs, and says which ones the tests do not notice.

    python3 tool/mutants.py              all files, counts only
    python3 tool/mutants.py heal --show  files with "heal" in the name, each unnoticed fault

Fails when a file has more unnoticed faults than LIMITS allows. The faults run
side by side in copies of the package; the checkout is never changed. The
weekly job (planted-faults.yml) shows only counts, because its log is public.
"""
import argparse
import os
import queue
import re
import shutil
import subprocess
import sys
import tempfile
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CORE = "packages/anthorum_core"

# File under lib/src: its tests, and how many faults may go unnoticed. Lower
# the number when a new test catches more.
LIMITS = {
    "folder_lock.dart": (["test/sharing/folder_lock_test.dart"], 99),
    "group_space.dart": (["test/sharing/group_space_test.dart", "test/sharing/group_space_delivery_test.dart",
                          "test/sharing/received_files_test.dart"], 99),
    "share.dart": (["test/sharing/share_test.dart"], 99),
    "heal_apply.dart": (["test/heal/heal_apply_test.dart", "test/heal/heal_guards_test.dart",
                         "test/heal/heal_run_test.dart"], 99),
}

SWAPS = [(re.compile(old), new) for old, new in [
    (r" == ", " != "), (r" != ", " == "), (r" && ", " || "), (r" \|\| ", " && "),
    (r" < ", " <= "), (r" > ", " >= "), (r"\btrue\b", "false"), (r"\bfalse\b", "true"),
    (r"\bcontinue;", ";"), (r"\breturn;", ";"), (r"if \(!", "if ("),
    (r"^\s+await [\w.!]+\([^;{]*\);$", ""),  # one step left out
]]


def faults(source):
    """(line number, new line) for each fault that fits in [source]."""
    for number, line in enumerate(source.split("\n")):
        if line.strip().startswith(("//", "import", "export", "assert")):
            continue
        for old, new in SWAPS:
            for match in old.finditer(line):
                yield number, line[:match.start()] + new + line[match.end():]


def outcome(result):
    if result.returncode == 0:
        return "unnoticed"
    return "does not compile" if "Failed to load" in result.stdout else "caught"


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("name", nargs="?", default="", help="only files with this in the name")
    parser.add_argument("--show", action="store_true", help="print each unnoticed fault")
    args = parser.parse_args()
    files = {name: value for name, value in LIMITS.items() if args.name in name}
    sources = {name: (ROOT / CORE / "lib/src" / name).read_text() for name in files}
    copies = queue.Queue()

    with tempfile.TemporaryDirectory() as temp:
        workers = os.cpu_count() or 2
        for number in range(workers):
            copy = Path(temp) / str(number)
            shutil.copytree(ROOT / "packages", copy / "packages",
                            ignore=shutil.ignore_patterns("build", "target", "rust", ".typst_flutter_prebuilt"))
            shutil.copytree(ROOT / ".dart_tool", copy / ".dart_tool",
                            ignore=shutil.ignore_patterns("flutter_build", "test_cli", "test"))
            shutil.copy(ROOT / "pubspec.yaml", copy)
            shutil.copy(ROOT / "pubspec.lock", copy)
            (copy / "typst").symlink_to(ROOT / "typst")
            copies.put(copy / CORE)

        def run(job):
            name, number, line = job
            folder = copies.get()
            target = folder / "lib/src" / name
            try:
                lines = sources[name].split("\n")
                if number is not None:
                    lines[number] = line
                target.write_text("\n".join(lines))
                return outcome(subprocess.run(["dart", "test", "-r", "compact", *files[name][0]], cwd=folder,
                                              capture_output=True, text=True, timeout=120))
            except subprocess.TimeoutExpired:
                return "caught"  # the fault never ends
            finally:
                target.write_text(sources[name])
                copies.put(folder)

        with ThreadPoolExecutor(workers) as pool:
            broken = [name for name, end in zip(files, pool.map(run, [(name, None, "") for name in files]))
                      if end != "unnoticed"]
            if broken:
                sys.exit(f"The tests fail without a planted fault: {', '.join(broken)}")
            jobs = [(name, *fault) for name in files for fault in faults(sources[name])]
            ends = list(pool.map(run, jobs))

    worse = False
    for name, (_, limit) in files.items():
        count = Counter(end for job, end in zip(jobs, ends) if job[0] == name)
        print(f"{name}: {count['caught']} caught, {count['unnoticed']} unnoticed (limit {limit})")
        worse |= count["unnoticed"] > limit
        if args.show:
            for (file, number, line), end in zip(jobs, ends):
                if file == name and end == "unnoticed":
                    print(f"  {number + 1}: {sources[name].splitlines()[number].strip()}\n      -> {line.strip()}")
    if worse:
        sys.exit("More faults go unnoticed than before: python3 tool/mutants.py --show names them.")


if __name__ == "__main__":
    main()
