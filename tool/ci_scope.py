#!/usr/bin/env python3
"""Pick the tests that a change touches: for CI, and for a session before a push.

    git diff --name-only --no-renames BASE HEAD | python3 tool/ci_scope.py
                                       # CI: code=, app=, core= and the numbers of their parts
    python3 tool/ci_scope.py --all     # CI: the same for every test (nightly, a release)
    python3 tool/ci_scope.py --tests [FILE...]
                                       # the picked files (default: changed since origin/main);
                                       # also tool/explore.sh --tests

A test is picked when it changed itself, or when it reaches a changed file:

- through imports, exports and parts (a conditional import counts with all its targets);
- through a path in a string: a test that reads `design/screens.json`, lists `lib` or starts
  `tool/roadmap.py`, also when the string stands in a helper, in the app or in a script.

A file outside SAFE (dependencies, Typst, native code, CI itself) and an empty list pick every test.
What this misses the nightly run finds: it runs all of them (nightly.yml).
Reads the files only: no Dart needed.
"""
import json
import math
import re
import subprocess
import sys
from collections import defaultdict
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import ci_shard  # noqa: E402
import cycles  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]

# Only text: no Dart test, analysis or build reads it. tool/test_ci.py fails when a test starts to.
TEXT = (
    "docs/audits/",
    "docs/dev/",
    "docs/plans/",
    "docs/research/",
    "docs/roadmap/",
    "docs/thesis/",
    "docs/README.md",
    "docs/ROADMAP.md",
    "site/",
    "AGENTS.md",
    "CLAUDE.md",
)

# Where a test can reach a file only by an import or by its name. Anything else picks every test.
SAFE = re.compile(
    r"(docs|design|skills|registry|browser|editors|arduino|android|ios|macos|linux|windows|integration_test|lib|test)/.+"
    r"|tool/(?!ci_).+"
    r"|packages/[^/]+/((lib|bin|test)/.+\.dart|test/.+|[^/]+\.md)"
    # Rust that no Dart test loads: cargo tests it (`make test-rust`).
    r"|packages/(anthorum_import_core|typst_flutter/rust)/.+"
    r"|\.github/workflows/(?!ci\.yml).+"
    r"|\.(claude|maestro)/.+|button_walk\.json|[A-Z_]+\.md")
EVERY = re.compile(r"(^|/)flutter_test_config\.dart$")

FOLDERS = {"app": "test", "core": "packages/anthorum_core/test"}
MOST = {"app": 5, "core": 2}  # machines for all tests; fewer tests get fewer
# A small choice on one full machine takes as long as all tests on five (measured 28 Dec 2026),
# so it gets half as much for each: then the analysis is the longest part.
SPEED = {"app": 2, "core": 1}

READER = re.compile(r".+\.dart|tool/.+\.(py|sh)")
COMMENT = re.compile(r"(^|\s)(//|#(?!!)).*")
QUOTED = re.compile(r"""'([^'\n]*)'|"([^"\n]*)\"""")
PATH = re.compile(r"(?:\.\./)*((?:[\w.@+-]+/)*[\w.@+-]+/?|)")
LISTED = re.compile(r"(?:Directory\(|\b(?:in|=) (?:const )?(?:<String>)?[\[{][^\]}]*)\s*$")
RUN = re.compile(r"tool/.+\.(py|sh|dart)|packages/[^/]+/bin/.+\.dart")
# Shipped code names folders of a vault or of any checkout (`notes/`, `lib/`): there only the
# whole path of a file that is no code counts, an asset.
SHIPPED = re.compile(r"(packages/[^/]+/)?lib/")
PY_IMPORT = re.compile(r"^\s*(?:import|from) (\w+)", re.M)


def needs_code_tests(files):
    return not files or not all(f.startswith(TEXT) for f in files)


def named(text):
    """(path, does it start in this package) for the paths in the strings of [text]; a folder ends with `/`."""
    lines = [COMMENT.sub("", line) for line in text.splitlines()]
    text = "\n".join(lines)
    for m in QUOTED.finditer(text):
        # `$root/docs/x.md` and `${root.path}/docs/x.md` start at docs, `docs/$name.md` ends at docs/.
        for n, piece in enumerate(re.split(r"\$\{[^}]*\}?|\$\w+|\{[^}]*\}|\s", m[1] or m[2] or "")):
            path = PATH.fullmatch(piece.strip("/") + ("/" if piece.endswith("/") else ""))
            path = path[1] if path else ""
            if not path.strip("./"):
                continue
            here = n == 0 and not piece.startswith("../")
            last = path.rsplit("/", 1)[-1]
            if path.endswith("/") or "." in last:
                yield path, here
            elif "/" in path or LISTED.search(text[max(0, m.start() - 300):m.start()]):
                yield path + "/", here


DECLARED = re.compile(r"^(?=[\w(])(?:(?:abstract|base|final|sealed|interface|mixin|const|late|external|covariant) )*"
                      r"(?:(?:class|mixin|enum|typedef|extension type(?: const)?|extension) (\w+)"
                      r"|(?:[^=;(]*? )?(?:get|set) (\w+)"
                      r"|[\w<>?,.()\[\]{} ]*?\b(\w+)(?:<[^=;]*>)?\s*(?:=|\(|;|=>|\{))", re.M)
EXTENSION = re.compile(r"^extension\b.*?^}", re.M | re.S)
# The formatter puts a member two spaces in, and what a member does deeper.
MEMBER = re.compile(r"^  (?=[\w(])(?:[^=;\n]*?\b(?:get|set|operator) |[^=;\n]*?)\b(\w+)(?:<[^()\n]*>)?\s*(?:\(|=>|\{|=|;)", re.M)
WORD = re.compile(r"\w+")


def declared(text):
    """The names another library can use [text] by; too many is safe.

    Members are left out: who calls one got the object from a file that is reached too. Only an
    extension's member can stand alone.
    """
    found = {name for names in DECLARED.findall(text) for name in names}
    for block in EXTENSION.findall(text):
        # An operator is used without a name: every importer counts, all say `import`.
        found |= {"import"} if " operator " in block else set(MEMBER.findall(block))
    return {name for name in found if name and name[0] != "_"} - {"Function", "library"}


def is_barrel(text):
    """Only exports: what it changes, the analysis finds."""
    code = cycles.DIRECTIVE.sub("", "\n".join(COMMENT.sub("", line) for line in text.splitlines()))
    return "export" in text and not re.sub(r"library[^;]*;", "", code).strip()


class Reach:
    def __init__(self, texts):
        self.texts, self.words = texts, {}
        self.users, self.names, self.own = defaultdict(set), defaultdict(set), defaultdict(set)
        self.barrels, self.parts = set(), defaultdict(set)
        for file, text in texts.items():
            if file.endswith(".dart"):
                for kind, target in cycles.directives(file, text):
                    self.users[target].add(file)
                    if kind == "part":
                        self.parts[file].add(target)
                if is_barrel(text):
                    self.barrels.add(file)
            elif file.endswith(".py"):
                for module in PY_IMPORT.findall(text):
                    self.users[f"tool/{module}.py"].add(file)
            for path, here in named(text):
                # `lib` in a package's test is the package's own folder.
                mine = here and file.startswith("packages/") and path.count("/") == 1 and path[-1] == "/"
                (self.own if mine else self.names)[path].add(file)
        self.tests = {f for f in texts if re.fullmatch(r"(packages/[^/]+/)?test/.+_test\.dart", f)}

    def uses(self, path):
        """The files that import [path]. Through a file of exports: those that say one of its names."""
        found = self.users[path] - self.barrels
        barrels = list(self.users[path] & self.barrels)
        for barrel in barrels:
            barrels += [b for b in self.users[barrel] & self.barrels if b not in barrels]
            found |= {u for u in self.users[barrel] - self.barrels if self.said(u) & self.said_by(path)}
        return found

    def said(self, file):
        if file not in self.words:
            self.words[file] = {w for f in (file, *self.parts[file]) for w in WORD.findall(self.texts.get(f, ""))}
        return self.words[file]

    def said_by(self, path):
        key = ("declared", path)
        if key not in self.words:
            self.words[key] = {n for f in (path, *self.parts[path]) for n in declared(self.texts.get(f, ""))}
        return self.words[key]

    def readers(self, path):
        """The files that name the changed file [path], or a folder it is in."""
        def by(name, inside=""):
            return {f for f in self.names.get(name, set()) | (self.own.get(name, set()) if inside else set()) if f.startswith(inside) and not SHIPPED.match(f)}

        found = set() if RUN.fullmatch(path) or path.endswith(".dart") else set(self.names.get(path, ()))
        package = re.match(r"packages/[^/]+/", path)
        for whole, inside in ((path, ""), (path[package.end():] if package else "", package and package[0])):
            parts = whole.split("/")
            for name in [whole, *("/".join(parts[:n]) + "/" for n in range(1, len(parts)))] if whole else []:
                found |= by(name, inside)
        if not path.endswith(".dart"):  # `join(folder, 'screens.json')`; Dart files are imported
            parts = path.split("/")
            for n in range(1, len(parts)):
                found |= by("/".join(parts[n:]))
        return found

    def starts(self, path):
        """The files that start the script or command [path], which itself reaches the change."""
        short = path.split("/", 2)[2] if path.startswith("packages/") else path
        return {f for name in (path, short) for f in self.names.get(name, ())
                if not SHIPPED.match(f)} if RUN.fullmatch(path) else set()

    def of(self, changed):
        changed = [c for c in changed if c not in self.barrels] + [f for c in changed if c in self.barrels for f in self.readers(c)]
        todo = [*changed, *(f for c in changed for f in self.readers(c))]
        seen = set(todo)
        while todo:
            path = todo.pop()
            new = (self.uses(path) | self.starts(path)) - seen
            seen |= new
            todo += new
        return sorted(seen & self.tests)


def git(*args, root=ROOT):
    return subprocess.run(["git", *args], cwd=root, check=True, capture_output=True, text=True).stdout


def from_disk(root=ROOT):
    return {n: (root / n).read_text(encoding="utf-8") for n in git("ls-files", "-z", "-co", "--exclude-standard", root=root).split("\0")
            if READER.fullmatch(n) and (root / n).is_file()}


def pick(changed, texts=None):
    """(why every test is needed or None, the picked test files)."""
    changed = [f for f in changed if not f.startswith(TEXT)] if changed else None
    if changed is None:
        return "no list of changed files", []
    for f in changed:
        if EVERY.search(f) or not SAFE.fullmatch(f):
            return f"any test can depend on {f}", []
    return None, Reach(from_disk() if texts is None else texts).of(changed) if changed else []


def outputs(changed):
    """The lines for $GITHUB_OUTPUT. `app` and `core`: `all` or the files; `..._parts`: the machines."""
    why, tests = pick(changed)
    print(f"Every test: {why}" if why else f"{len(tests)} test files", file=sys.stderr)
    out = [f"code={'true' if needs_code_tests(changed) else 'false'}"]
    for name, folder in FOLDERS.items():
        # A package runs its tests from its own folder.
        base = folder.removesuffix("test")
        every = [p for p in (ROOT / folder).rglob("*_test.dart")]
        mine = every if why else [ROOT / t for t in tests if t.startswith(folder + "/")]
        share = sum(map(ci_shard.weight, every)) / MOST[name]
        count = math.ceil(SPEED[name] * sum(map(ci_shard.weight, mine)) / share)
        count = min(max(count, 1), len(mine), MOST[name])
        out.append(f"{name}={'all' if why else ' '.join(p.relative_to(ROOT / base).as_posix() for p in mine)}")
        out.append(f"{name}_parts={json.dumps(list(range(count)))}")
    return out


def show(files):
    """What a session runs: the app's tests on stdout, the ones of packages as commands on stderr."""
    if not files:
        base = git("merge-base", "HEAD", "origin/main").strip()
        files = [*git("diff", "--name-only", "--no-renames", "-z", base).split("\0"),
                 *git("ls-files", "--others", "--exclude-standard", "-z").split("\0")]
        files = sorted({f for f in files if f})
        if not files:
            print("Nothing changed since origin/main.", file=sys.stderr)
            return
    else:
        files = [str(p.resolve().relative_to(ROOT)) if (p := Path(f)).exists() else f for f in files]
    why, tests = pick(files)
    if why:
        print("all")
        print(f"Run every test: {why}", file=sys.stderr)
        return
    app = [t for t in tests if t.startswith("test/")]
    print("\n".join(app), end="\n" if app else "")
    print(f"{len(files)} changed files reach {len(app)} app tests and {len(tests) - len(app)} package tests.", file=sys.stderr)
    if not app:
        print("No app tests: do not run a bare `flutter test`.", file=sys.stderr)
    packages = defaultdict(list)
    for t in tests[:]:
        if m := re.match(r"(packages/[^/]+)/(.+)", t):
            packages[m[1]].append(m[2])
    for folder, mine in packages.items():
        tool = "flutter" if "sdk: flutter" in (ROOT / folder / "pubspec.yaml").read_text(encoding="utf-8") else "dart"
        print(f"Also run: (cd {folder} && {tool} test {' '.join(mine)})", file=sys.stderr)


if __name__ == "__main__":
    if sys.argv[1:2] == ["--tests"]:
        show(sys.argv[2:])
    else:
        print("\n".join(outputs([] if sys.argv[1:] == ["--all"] else [line.strip() for line in sys.stdin if line.strip()])))
