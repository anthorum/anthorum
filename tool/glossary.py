#!/usr/bin/env python3
"""Name the words of the app that stand for several things.

    python3 tool/glossary.py            # each word, its meanings and where they are
    python3 tool/glossary.py board      # one word, every text
    python3 tool/glossary.py --check    # fails on a use that has no meaning yet

tool/glossary.json holds the words and, for each, its meanings as rules
"file glob" or "file glob :: regular expression on the text". The first rule
that fits decides; "ignore" holds rules for texts nobody reads. A text that fits none is a new meaning or a new place: use
another word, or add the rule there.

Only texts in lib/ that look like something a person reads count: with a space
or a capital first letter, and not a key, a log entry or an error for code.
A lone lower-case word ('board') is not seen.

A word with "guides": true is also looked for in what people read outside the
app: the handbook, the website and the pages of the tutorial (GUIDES), line by
line, without code. There too, a button the tutorial names (`*New page*`) must
be a text of the app, so a lesson cannot keep a name the app gave up.
"""
import json
import re
import sys
from fnmatch import fnmatchcase
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WORDS = Path(__file__).with_name("glossary.json")
NOT_READ = re.compile(
    r"(?:\b(?:Key|ValueKey|PageStorageKey|RegExp|StateError|ArgumentError|FormatException|debugPrint)"
    r"(?:<\w+>)?|\.record)\(\s*$|^\s*(?:import|export|part)\b[^;]*$")


GUIDES = ("USER_MANUAL.md", "site/content/**/*.md", "assets/sample_vault/**/*.typ", "docs/*.md")
# Guides in docs/ for people who build on the app: they use the words of the
# commands, the file format and the code, or a tool writes them.
FOR_BUILDERS = {f"docs/{name}.md" for name in (
    "README", "ROADMAP", "app-folders", "audio-transcription", "commands", "design-system", "editors", "extension-packs",
    "graph-format", "mcp", "parts", "sample-vault", "sharing", "tylog-ecosystem", "vault-format")}
# Not prose: code, the address of a link, a quoted id in a Typst call.
NOT_PROSE = re.compile(r"`[^`]*`|\]\([^)]*\)|https?://\S+|\"[^\"]*\"")
NAMED = re.compile(r"(?<![\w*])\*([^*\n]{2,60})\*(?!\w)")


def prose(root):
    """(path, line, text without code) of each line of the guides."""
    for pattern in GUIDES:
        for file in sorted(root.glob(pattern)):
            path = file.relative_to(root).as_posix()
            if path in FOR_BUILDERS:
                continue
            fenced = False
            for number, line in enumerate(file.read_text(encoding="utf-8").splitlines(), 1):
                if line.lstrip().startswith("```"):
                    fenced = not fenced
                    continue
                text = "" if fenced else " ".join(NOT_PROSE.sub(" ", line).split())
                if text:
                    yield path, number, text


def drawn(root):
    """The app, and the packages that draw screens for it."""
    folders = [root / "lib", *(p / "lib" for p in (root / "packages").glob("anthorum_*") if p.name != "anthorum_core")]
    return sorted(file for folder in folders for file in folder.rglob("*.dart"))


def tutorial_names(root):
    """Names the tutorial gives in *stars* that the app does not show.

    A lead-in that ends a sentence (`*It is yours.*`) is no name, and a name of
    the tutorial's own content (a board, a saved search) stands in its files.
    """
    shown = {" ".join(text.split()) for file in drawn(root)
             for _, before, text in strings(file.read_text(encoding="utf-8")) if is_read(before, text)}
    sample = root / "assets" / "sample_vault"
    own = "\n".join(f.read_text(encoding="utf-8", errors="ignore")
                    for f in sample.rglob("*") if f.suffix in {".typ", ".json", ".yml"})
    own = NAMED.sub(" ", own)
    out = []
    for file in sorted(sample.rglob("*.typ")):
        for number, line in enumerate(file.read_text(encoding="utf-8").splitlines(), 1):
            for name in NAMED.findall(line):
                if name[-1] not in ".:?!" and name not in shown and name not in own:
                    out.append(f'{file.relative_to(root).as_posix()}:{number}: the tutorial names "{name}", '
                               "which the app does not show")
    return out


def strings(code):
    """(line, the code before it on that line, text) of each Dart string.

    `${...}` becomes "…" in the text; strings inside it are given on their own.
    """
    found = []

    def string(at, raw):
        start, place = at - raw, len(found)
        mark = code[at] * 3 if code.startswith(code[at] * 3, at) else code[at]
        at += len(mark)
        text = []
        while at < len(code) and not code.startswith(mark, at):
            if len(mark) == 1 and code[at] == "\n":
                break  # not a string after all
            if code[at] == "\\" and not raw:
                text.append(" " if code[at + 1:at + 2] == "n" else code[at + 1:at + 2])
                at += 2
            elif code.startswith("${", at) and not raw:
                text.append("…")
                at = plain(at + 2, True)
            else:
                text.append(code[at])
                at += 1
        line = code.rfind("\n", 0, start) + 1
        # A call that is broken over two lines: look at the line above too.
        before = code[line:start]
        if not before.strip():
            before = code[code.rfind("\n", 0, max(line - 1, 0)) + 1:start]
        found.insert(place, (code.count("\n", 0, start) + 1, before, "".join(text)))
        return at + len(mark)

    def plain(at, inside):
        depth = 0
        while at < len(code):
            c = code[at]
            if code.startswith("//", at):
                end = code.find("\n", at)
                at = len(code) if end < 0 else end
            elif code.startswith("/*", at):
                end = code.find("*/", at)
                at = len(code) if end < 0 else end + 2
            elif c in "'\"":
                raw = code[at - 1:at] == "r" and not re.match(r"\w", code[at - 2:at - 1])
                at = string(at, raw)
            else:
                if inside and c == "}" and not depth:
                    return at + 1
                depth += (c == "{") - (c == "}")
                at += 1
        return at

    plain(0, False)
    return sorted(found, key=lambda f: f[0])


def is_read(before, text):
    return (" " in text.strip() or text[:1].isupper()) and not NOT_READ.search(before)


def meaning(rules, path, text):
    for name, places in rules.items():
        for place in places:
            glob, _, pattern = place.partition(" :: ")
            if fnmatchcase(path, glob) and (not pattern or re.search(pattern, text)):
                return name
    return None


def uses(root, words):
    """word -> meaning (None: not in the glossary) -> [(path, line, text)]"""
    out = {word: {name: [] for name in entry["meanings"]} for word, entry in words.items()}
    match = {w: re.compile(rf"\b(?:{e['match']})\b", re.I) for w, e in words.items()}
    def note(path, line, text, among):
        for word in among:
            skip = {"": words[word].get("ignore", [])}
            if match[word].search(text) and meaning(skip, path, text) is None:
                name = meaning(words[word]["meanings"], path, text)
                out[word].setdefault(name, []).append((path, line, " ".join(text.split())))

    guided = [word for word, entry in words.items() if entry.get("guides")]
    for path, line, text in prose(root) if guided else ():
        note(path, line, text, guided)
    for file in drawn(root):
        path = file.relative_to(root).as_posix()
        code = file.read_text(encoding="utf-8")
        if not any(m.search(code) for m in match.values()):
            continue
        for line, before, text in strings(code):
            if not is_read(before, text):
                continue
            note(path, line, text, words)
    return out


def unknown(found):
    return [f'{path}:{line}: "{text}" uses "{word}" in a way tool/glossary.json does not name'
            for word, by in found.items() for path, line, text in by.get(None, [])]


def report(found, every=False):
    out = []
    for word, by in found.items():
        named = {name: at for name, at in by.items() if name and at}
        out.append(f'"{word}" means {len(named)} thing{"" if len(named) == 1 else "s"}:')
        for name, at in named.items():
            out.append(f"  {name} ({len(at)} text{'' if len(at) == 1 else 's'})")
            out += [f'    {path}:{line}  "{text[:90]}"' for path, line, text in (at if every else at[:1])]
    return "\n".join(out)


def main(argv):
    words = json.loads(WORDS.read_text(encoding="utf-8"))
    check = argv == ["--check"]
    if argv and not check:
        if len(argv) > 1 or argv[0] not in words:
            sys.exit(f"{__doc__}\nWords: {', '.join(words)}")
        words = {argv[0]: words[argv[0]]}
    found = uses(ROOT, words)
    if not check:
        print(report(found, every=bool(argv)))
    missing = unknown(found) + (tutorial_names(ROOT) if check or not argv else [])
    if missing:
        sys.exit("\n".join(missing))


if __name__ == "__main__":
    main(sys.argv[1:])
