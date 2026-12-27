#!/usr/bin/env python3
"""Count habits that hide or lose something; the counts may only fall.

    python3 tool/ratchet.py               # the counts, --list for every place
    python3 tool/ratchet.py --base HEAD^1 # CI: fails when a count is higher than at that commit

The commit before is the ceiling, as in cycles.py: no stored list, so pull
requests never conflict over it. RULES says what counts and what to use
instead. Reads the files only: no Dart needed. Tests, generated files and
packages/button_walk (a test tool) are left out.
"""
import argparse
import re
import sys
from collections import Counter

from cycles import GENERATED, from_commit, from_disk

COMMENT = re.compile(r"^[ \t]*//.*$|[ \t]//[ \t].*$", re.M)
# Where a text reaches the screen: a call, or a field a widget shows. SelectableText is
# left out: it is how a Details button shows the raw error, to copy it.
SINK = re.compile(r"\b(?:showSnack|showSettingsError|SnackBar|(?<!Selectable)Text|AppBanner)\(|"
                  r"\b(?!on[A-Z])_?(?:\w*[sS]tatus|\w*[eE]rror|\w*[eE]rrorText|\w*[mM]essage|\w*[fF]ailure|hint|subtitle)\s*(?:=(?![=>])|:)")
# An error put into a text as it is.
RAW = re.compile(r"\$(?:e|err|error|failure|exception)\b|\$\{(?:e|err|error|failure|exception)\}|"
                 r"\b(?:e|err|error|failure|exception)\.(?:message\b|toString\(\))")

# Where screens are: the app, and the packages that draw.
IN_SCREENS = re.compile(r"lib/|packages/anthorum_(?!core/)\w+/lib/")
IN_CORE = re.compile(r"lib/|packages/anthorum_\w+/(?:lib|bin)/")
IN_LIBS = re.compile(r"lib/|packages/(?!button_walk/)[^/]+/lib/")


def end_of(text, start, stops):
    """Where the expression that starts at start ends: at a stop outside brackets and strings."""
    depth, quote, at = 0, None, start
    while at < len(text):
        c = text[at]
        if quote:
            if c == "\\":
                at += 1
            elif text.startswith(quote, at):
                at += len(quote) - 1
                quote = None
        elif c in "'\"":
            quote = c * 3 if text.startswith(c * 3, at) else c
            at += len(quote) - 1
        elif c in "([{":
            depth += 1
        elif c in ")]}":
            if depth == 0:
                return at
            depth -= 1
        elif c in stops and depth == 0:
            return at
        at += 1
    return at


def raw_errors(text):
    """Offsets of the raw errors inside a text that goes to the screen."""
    found = set()
    for sink in SINK.finditer(text):
        end = end_of(text, sink.end(), "" if sink[0].endswith("(") else ",;")
        found |= {m.start() for m in RAW.finditer(text, sink.end(), end)}
    return sorted(found)


def matches(pattern):
    compiled = re.compile(pattern)
    return lambda text: [m.start() for m in compiled.finditer(text)]


def direct_writes(text):
    """Offsets of the writes that replace a file in place; a line added to a log is not one."""
    return [m.start() for m in re.finditer(r"\.writeAsString(?:Sync)?\(", text)
            if "FileMode.append" not in text[m.end():end_of(text, m.end(), "")]]


INDEX = r"(?:\w+[!?]?\.)*_?(?:\w*I|i)ndex!?"
SAME_INDEX = re.compile(rf"\bidentical\(\s*{INDEX}\s*,\s*{INDEX}\s*,?\s*\)|"
                        rf"\bold\w*\.{INDEX} [!=]= {INDEX}(?![\w.(\[])")


def index_objects(text):
    """Offsets where a VaultIndex is compared as an object, or a value is kept for one in an Expando."""
    if "VaultIndex" not in text:
        return []
    found = []
    for m in SAME_INDEX.finditer(text):
        # The whole condition: one that also reads the revision sees a change.
        start = max(text.rfind(c, 0, m.start()) for c in ";{}") + 1
        if "evision" not in text[start:end_of(text, m.end(), ";{")]:
            found.append(m.start())
    for name in re.findall(r"\b(\w+) = Expando\b", text):
        found += [m.start() for m in re.finditer(rf"\b{name}\[{INDEX}\]", text)]
    return sorted(set(found))


# name: (files, finder, what to do instead)
RULES = {
    "Raw errors on screen": (
        IN_SCREENS, raw_errors,
        "Say it in plain words: guarded() or showError() (packages/anthorum_ui/lib/ds/guarded.dart, snack.dart), errorText() for a "
        "text of your own, LoadView for something that loads. They keep the raw error in the log and behind Details."),
    "Errors swallowed whole": (
        IN_CORE, matches(r"(?<!\w )\bcatch \(_|\bcatchError\(\(_|\bon Object \{"),
        "Name what you expect (on FileSystemException catch (_)), or log it: AppLog.instance?.record(...)."),
    "Direct file writes": (
        IN_CORE, direct_writes,
        "A crash halfway leaves half a file: use the vault's storage, or writeFileAtomic (anthorum_core, storage.dart)."),
    "Bare network clients": (
        re.compile(r"(?!packages/anthorum_ui/lib/http_limits\.dart)(?:lib/|packages/anthorum_\w+/(?:lib|bin)/)"),
        matches(r"\bHttpClient\("),
        "Use limitedClient() with sendWithin() (package:anthorum_ui/http_limits.dart): a silent server must not hold the app."),
    "Prints in the app": (
        IN_LIBS, matches(r"(?<![\w.$])print\("),
        "Use AppLog, which stays on the device; print reaches the system log."),
    "Index compared as an object": (
        IN_SCREENS, index_objects,
        "A rescan changes the index in place, so the object stays the same while its notes do not, and the screen keeps old text. "
        "Keep values with index.view(...), or compare index.viewsRevision (lib/index_views.dart)."),
}


def count(texts):
    """{rule: Counter of (file, line of code)}, with the first line number of each in places."""
    counts, places = {name: Counter() for name in RULES}, {}
    for file, text in sorted(texts.items()):
        if GENERATED.search(file):
            continue
        # Same length, so that line numbers stay right.
        text = COMMENT.sub(lambda m: " " * len(m[0]), text)
        for name, (files, find, _) in RULES.items():
            if not files.match(file):
                continue
            for at in find(text):
                start = text.rfind("\n", 0, at) + 1
                line = text[start:text.find("\n", at) if "\n" in text[at:] else len(text)].strip()
                counts[name][file, line] += 1
                places.setdefault((file, line), text.count("\n", 0, at) + 1)
    return counts, places


def problems(now, before):
    """What is worse than before; empty when nothing is."""
    (new, places), (old, _) = count(now), count(before)
    out = []
    for name, (_, _, instead) in RULES.items():
        if new[name].total() > old[name].total():
            out.append("\n".join(
                [f"{name}: {old[name].total()} before, {new[name].total()} now. {instead}"]
                + [f"  new: {file}:{places[file, line]} {line}" for file, line in sorted(new[name] - old[name])]))
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--base", metavar="COMMIT", help="fail when a count is higher than at this commit")
    parser.add_argument("--list", action="store_true", help="every place too")
    args = parser.parse_args()
    texts = from_disk()
    if args.base:
        found = problems(texts, from_commit(args.base))
        print("\n".join(found) or "No count is higher than before.")
        return 1 if found else 0
    counts, places = count(texts)
    for name, rows in counts.items():
        print(f"{rows.total():4} {name}")
        if args.list:
            for (file, line), n in sorted(rows.items()):
                print(f"       {file}:{places[file, line]} {line}" + (f" (x{n})" if n > 1 else ""))
    return 0


if __name__ == "__main__":
    sys.exit(main())
