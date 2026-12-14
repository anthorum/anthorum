#!/usr/bin/env python3
"""Build the stage 2 task texts of the agent memory pilot: tests hidden.

Stage 1 gave the agent the solution's tests, so every arm solved every task
(RESULTS-stage1.md). Stage 2 keeps the same 24 tasks, bases and checks, but
the agent no longer sees the tests. Most of these tests call functions,
fields or named parameters that do not exist at the base, so hiding them
alone would test whether the agent guesses a name, not whether it can do
the task. The task text therefore lists the signatures (never the bodies)
of the declarations the hidden tests call that the solution adds or
changes.

Run once from the repository root with the full history fetched:

  python3 tool/memory_pilot/stage2.py

Writes tool/memory_pilot/tasks/<id>/hidden.json ({"text", "api"}). The
output is committed before any stage 2 run, like stage 1's task set.
"""

import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TASKS = ROOT / "tool/memory_pilot/tasks"

TYPE_KEYWORDS = ("class", "enum", "mixin", "extension", "typedef")
MEMBER_HOSTS = re.compile(
    r"^(?:(?:abstract|sealed|base|final|interface|mixin)\s+)*"
    r"(?:class|mixin|extension|enum)\b"
)
IDENT = re.compile(r"\b[A-Za-z_$][A-Za-z0-9_$]*\b")
DART_WORDS = set(
    "abstract as assert async await base break case catch class const continue"
    " covariant default deferred do dynamic else enum export extends extension"
    " external factory false final finally for Function get hide if implements"
    " import in interface is late library mixin new null on operator part"
    " required rethrow return sealed set show static super switch sync this"
    " throw true try typedef var void when while with yield".split()
)


def strip_code(src):
    """Dart source with comments removed and string literals emptied.

    Interpolated code inside strings goes too; that is fine here, since only
    declarations and the identifiers a test calls matter.
    """
    out, i, n = [], 0, len(src)
    while i < n:
        c = src[i]
        if src.startswith("//", i):
            j = src.find("\n", i)
            i = n if j < 0 else j
            continue
        if src.startswith("/*", i):
            depth, i = 1, i + 2
            while i < n and depth:
                if src.startswith("/*", i):
                    depth, i = depth + 1, i + 2
                elif src.startswith("*/", i):
                    depth, i = depth - 1, i + 2
                else:
                    i += 1
            out.append(" ")
            continue
        if c in "'\"":
            raw = i > 0 and src[i - 1] == "r" and (i < 2 or not src[i - 2].isalnum())
            quote = src[i:i + 3] if src[i:i + 3] in ("'''", '"""') else c
            i += len(quote)
            while i < n and not src.startswith(quote, i):
                if src[i] == "\\" and not raw:
                    i += 2
                    continue
                if src.startswith("${", i) and not raw:
                    depth, i = 1, i + 2
                    while i < n and depth:
                        if src[i] == "{":
                            depth += 1
                        elif src[i] == "}":
                            depth -= 1
                        i += 1
                    continue
                if quote == c and src[i] == "\n":
                    break
                i += 1
            i += len(quote)
            out.append(c + c)
            continue
        out.append(c)
        i += 1
    return "".join(out)


def identifiers(src):
    return {w for w in IDENT.findall(strip_code(src)) if w not in DART_WORDS}


def _squash(text):
    text = re.sub(r"@\w+(?:\.\w+)*(?:\([^()]*\))?\s*", "", text)
    return re.sub(r"\s+", " ", text).strip()


def declarations(src):
    """Top-level and class-member declarations of a Dart file.

    Returns dicts {sig, host, names, params}: the signature as written (no
    body), the enclosing class/extension header or None, the declared names
    and the parameter names. A light scanner, not a parser: it is checked by
    test_stage2.py and its output is reviewed before it is committed.
    """
    code = strip_code(src)
    decls = []
    stack = []  # entries: ("block", header) or ("inner", None)
    paren = 0
    start = 0
    arrow = False
    i, n = 0, len(code)

    def level():
        return [h for k, h in stack if k == "block"]

    def record(header, end):
        blocks = level()
        if any(k == "inner" for k, _ in stack):
            return
        host = None
        if len(blocks) == 1 and MEMBER_HOSTS.match(blocks[0]):
            host = blocks[0]
        elif blocks:
            return
        sig = _squash(header)
        if not sig or sig.startswith(("import ", "export ", "part ", "library ")):
            return
        names, params = parse_signature(sig)
        if names or params:
            decls.append({"sig": sig, "host": host, "names": names,
                          "params": params, "end": end})

    while i < n:
        c = code[i]
        if c in "([":
            paren += 1
        elif c in ")]":
            paren -= 1
        elif c == "{":
            if paren > 0 or arrow:
                stack.append(("inner", None))
            else:
                header = code[start:i]
                record(header, "{")
                stack.append(("block", _squash(header)))
                start = i + 1
        elif c == "}":
            if stack:
                stack.pop()
            if paren <= 0 and not arrow:
                start = i + 1
        elif c == "=" and code.startswith("=>", i) and paren == 0 and not arrow:
            if not any(k == "inner" for k, _ in stack):
                record(code[start:i], "=>")
                arrow = True
            i += 2
            continue
        elif c == ";" and paren == 0:
            if not arrow and not any(k == "inner" for k, _ in stack):
                record(code[start:i], ";")
            arrow = False
            start = i + 1
        i += 1
    return decls


def _top_level_paren(sig):
    """Index of the parameter list's `(`: the first top-level `(` that
    follows a name or a type argument (a record return type has none)."""
    depth = 0
    for i, c in enumerate(sig):
        if c in "(<[{":
            if c == "(" and depth == 0 and re.search(r"[\w$>]\s*$", sig[:i]):
                return i
            depth += 1
        elif c in ")>]}":
            depth -= 1
        elif c == "=" and depth == 0:
            return -1
    return -1


def _split_top(text, sep=","):
    parts, depth, cur = [], 0, []
    for c in text:
        if c in "(<[{":
            depth += 1
        elif c in ")>]}":
            depth -= 1
        if c == sep and depth == 0:
            parts.append("".join(cur))
            cur = []
        else:
            cur.append(c)
    parts.append("".join(cur))
    return [p.strip() for p in parts if p.strip()]


def parse_signature(sig):
    """Declared names and parameter names of one signature."""
    m = re.match(
        r"^(?:(?:abstract|sealed|base|final|interface|mixin)\s+)*"
        r"(class|enum|mixin|extension|typedef)\s+([A-Za-z_$][\w$]*)", sig)
    if m:
        return [m.group(2)], []
    if re.match(r"^(return|if|for|while|switch|throw|assert|await|yield|else|do|try)\b", sig):
        return [], []
    p = _top_level_paren(sig)
    if p < 0:
        # field: [static] [final|const|late|var] Type a = …, b
        body = sig.split("=", 1)[0].strip()
        m = re.search(r"(?:\bget\s+|\bset\s+)?([A-Za-z_$][\w$]*)\s*$", body)
        if not m or m.group(1) in DART_WORDS:
            return [], []
        head = body[: m.start(1)].strip()
        if not head and not re.search(r"\bget\s+$", body[: m.end(1)]):
            return [], []  # a bare expression, not a declaration
        if re.search(r"[^\w\s<>?,.\[\]$]", head):
            return [], []
        return [m.group(1)], []
    head = sig[:p].rstrip()
    m = re.search(r"([A-Za-z_$][\w$]*(?:\.[A-Za-z_$][\w$]*)?)\s*(?:<[^()]*>)?$", head)
    if not m:
        return [], []
    name = m.group(1)
    before = head[: m.start(1)].strip()
    is_ctor = "." in name or before.endswith("factory") or before.endswith("const")
    if not before and not is_ctor and not name[:1].isupper():
        return [], []  # a call like `foo(x)`, not a declaration
    if re.search(r"[^\w\s<>?,.\[\](){}$]", before):
        return [], []  # record and function types may hold () and {}
    # parameter list: matching paren
    depth, j = 0, p
    while j < len(sig):
        if sig[j] == "(":
            depth += 1
        elif sig[j] == ")":
            depth -= 1
            if depth == 0:
                break
        j += 1
    inner = sig[p + 1:j]
    params = []
    for group in _split_top(inner):
        group = group.strip()
        named = group[:1] == "{" and group[-1:] == "}"
        if group[:1] in "{[" and group[-1:] in "}]":
            items = _split_top(group[1:-1])
        else:
            items = [group]
        for item in items:
            decl = item.split("=", 1)[0].strip()
            if ":" in decl:
                return [], []  # named argument of a call
            pm = re.search(r"(?:\bthis\.|\bsuper\.)?([A-Za-z_$][\w$]*)\s*$", decl)
            if not pm:
                continue
            typed = decl[: pm.start()].strip()
            if not typed and not re.search(r"\b(this|super)\.", decl) and len(items) and \
                    not before and not is_ctor:
                return [], []
            params.append(("{}" if named else "") + pm.group(1))
    return [name.split(".")[-1]] if name else [], params


def api_for(base_files, solution_files, test_idents):
    """Signatures the hidden tests need: declarations the solution adds or
    changes whose new name or new parameter the tests use."""
    out = []
    for path, sol_src in solution_files.items():
        base_src = base_files.get(path) or ""
        base_decls = declarations(base_src)
        base_by_name = {}
        for d in base_decls:
            for nm in d["names"]:
                base_by_name.setdefault((d["host"], nm), []).append(d)
        base_sigs = {(d["host"], d["sig"]) for d in base_decls}
        for d in declarations(sol_src):
            if (d["host"], d["sig"]) in base_sigs:
                continue
            if _private(d["host"]) or all(nm.startswith("_") for nm in d["names"]):
                continue  # a test cannot call it
            olds = [o for nm in d["names"] for o in base_by_name.get((d["host"], nm), [])]
            old_params = {p for o in olds for p in o["params"]}
            if not olds:
                needed = set(d["names"]) & test_idents
            else:
                # a caller sees a new named parameter by its name, a new
                # positional one only as a changed call of a known name
                added = [p for p in d["params"] if p not in old_params]
                needed = {p[2:] for p in added if p.startswith("{}")} & test_idents
                positional = [p for p in d["params"] if not p.startswith("{}")]
                old_positional = [[p for p in o["params"] if not p.startswith("{}")]
                                  for o in olds]
                if set(d["names"]) & test_idents and \
                        all(len(positional) != len(op) for op in old_positional):
                    needed |= set(d["names"])
            if needed:
                host = d["host"]
                if host and _private(host) is False and \
                        not any(b["host"] is None and b["sig"] == host for b in base_decls) \
                        and host not in out:
                    out.append(host)
                line = d["sig"]
                if host and not d["sig"].startswith(TYPE_KEYWORDS):
                    host_name = re.sub(r"\s*\b(extends|implements|with|on)\b.*$", "", host)
                    line = f"{host_name}: {line}"
                if line not in out:
                    out.append(line)
    return out


def _private(host):
    if not host:
        return False
    m = re.search(r"\b(?:class|mixin|extension|enum)\s+([\w$]+)", host)
    return bool(m and m.group(1).startswith("_"))


def git(*args):
    r = subprocess.run(["git", *args], cwd=ROOT, capture_output=True, text=True)
    return r.stdout if r.returncode == 0 else None


def hidden_text(task, api):
    lines = task["text"].split("\n\nThe tests that describe")[0]
    parts = [lines]
    if api:
        parts.append(
            "The checks call these declarations, which the change adds or "
            "changes (signatures only; a member starts with its class):\n" + "\n".join(f"- {a}" for a in api))
    parts.append(
        "Tests in packages/tylog_core will check the result after you stop; "
        "they are not in the working tree. Make the change in "
        "packages/tylog_core without breaking the existing tests. You may "
        "add your own tests.")
    return "\n\n".join(parts)


def main():
    for folder in sorted(TASKS.iterdir()):
        path = folder / "task.json"
        if not path.exists():
            continue
        task = json.loads(path.read_text())
        test_idents = set()
        for t in task["given_tests"]:
            src = git("show", f"{task['solution']}:{t}")
            if src is None:
                sys.exit(f"{task['id']}: no history for {t}; fetch the full history")
            test_idents |= identifiers(src)
        base_files, sol_files = {}, {}
        for lib in task["solution_lib_files"]:
            sol = git("show", f"{task['solution']}:{lib}")
            if sol is None or not lib.endswith(".dart"):
                continue
            sol_files[lib] = sol
            base_files[lib] = git("show", f"{task['base']}:{lib}") or ""
        api = api_for(base_files, sol_files, test_idents)
        out = {"text": hidden_text(task, api), "api": api}
        (folder / "hidden.json").write_text(json.dumps(out, indent=2) + "\n")
        print(task["id"], len(api), "signatures", file=sys.stderr)


if __name__ == "__main__":
    main()
