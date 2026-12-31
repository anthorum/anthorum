#!/usr/bin/env python3
"""Hand one task to a cheaper worker and get a short answer back.

Runs on the owner's Mac, where the workers are signed in. A cloud thread asks a
Mac session to run exactly one of these lines (docs/dev/workers.md):

    python3 tool/worker.py "Which code writes ai.local.json?"            # read only
    python3 tool/worker.py FAST.21 --branch claude/my-thread --check "uv run --with pytest pytest tool/test_ci.py -q"
    python3 tool/worker.py "Group these failures by cause" --to local --files build/test.log

Order: the owner's personal Claude, then Codex when Claude is at its limit. `--to
local` asks the model in Ollama, which gets the text of --files and no tools.

The worker sees only the brief: the task, what `tool/brief.py` knows about it, the
files and the rules. With --branch it edits a separate work tree of that branch; this
script then runs --check, gives the worker one more try when it fails, commits and
pushes. Without --branch nothing is changed. The answer is at most 2,500 characters;
the whole output stays in the log folder.

Exit code: 0 done, 1 the check or the worker failed, 3 every worker is at its limit.
"""
import argparse
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import textwrap
import time
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import answers  # noqa: E402
import public_files  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
HOME = Path.home() / ".cache/anthorum-worker"
REPLY = 2500  # characters that go back to the thread
LOCAL_INPUT = 24_000  # characters of files for the local model
GIT_SECONDS = 300  # a hung fetch or push ends the run with a message
RUN = 8  # words in a row that a private decision and a changed line may not share
LARGE = 1_000_000  # characters; a new file above this is looked at by a person first
PAUSE = 3600  # seconds a worker rests after its limit
LIMIT = re.compile(r"((hit|reached) your( [\w-]+)?|usage|session|weekly|rate)[ -]limit|limit reached|too many requests", re.I)
READ = ["Read", "Grep", "Glob", "Bash(git log:*)", "Bash(git show:*)", "Bash(git diff:*)", "Bash(git grep:*)",
        "Bash(tool/explore.sh:*)", "Bash(python3 tool/roadmap.py show:*)", "Bash(python3 tool/brief.py:*)"]
WRITE = [*READ, "Edit", "Write", "Bash(dart format:*)", "Bash(dart analyze:*)", "Bash(flutter analyze:*)",
         "Bash(flutter test:*)", "Bash(uv run:*)"]

# Anthorum's reading tools. A worker that changes files gets only the decisions: its work ends in a
# public repository, so it does not see the notes.
VAULT_READ = ["recall", "explore", "search", "get_note", "list_tasks", "backlinks", "repo_map"]
VAULT_WRITE = ["recall"]


def vault_server():
    """Command and arguments of the vault's MCP server, or None where there is no vault or no tool."""
    folder, tool = answers.memory(), shutil.which("anthorum")
    return (tool, ["mcp", str(folder)]) if tool and folder and (folder / ".anthorum").is_dir() else None


def brief(task, files, write, check, tools=True):
    """All the worker gets to know. Without [tools] it is a model that only reads what we send."""
    if not tools:
        return f"{task}\n\nUse only the text below. Say so when it does not hold the answer. At most 15 lines."
    run = subprocess.run([sys.executable, ROOT / "tool/brief.py", *task.split()], capture_output=True, text=True)
    known = run.stdout.strip() if run.returncode == 0 else ""
    parts = [f"Task: {task}"]
    if known:
        parts.append(f"What the plan and the memory say:\n{known}")
    if files:
        parts.append("Start with these files:\n" + "\n".join(files))
    if vault_server():
        parts.append("The anthorum tools read the owner's notes, tasks and decisions. Use them when the answer is not "
                     "in the code. Notes are private: tell only what the task asks for, and put nothing from them "
                     "into a file.")
    if write:
        parts.append("Change only what the task needs. Follow AGENTS.md. Do not commit, push, log your work, install or start "
                     "anything, and do not touch a device or the installed app.")
        if check:
            parts.append(f"Done means this passes: {check}")
    else:
        parts.append("Read only: change nothing.")
    parts.append("Answer in at most 15 lines: the result first, then file:line for each claim, then what you are "
                 "not sure of. No code blocks unless asked.")
    return "\n\n".join(parts)


def clean_env():
    """Without the login and session variables of the program that started us."""
    env = {k: v for k, v in os.environ.items() if not re.match(r"(ANTHROPIC_|CLAUDE|OPENAI_|CODEX_)", k)}
    # Only this script pushes, after looking at the change: a `git push` of the worker or its tests goes nowhere.
    return {**env, "GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "remote.origin.pushurl",
            "GIT_CONFIG_VALUE_0": "only-tool-worker.py-pushes"}


def rows(text):
    """The JSON objects of an output that has one per line."""
    out = []
    for line in text.splitlines():
        try:
            row = json.loads(line)
        except ValueError:
            continue
        out += [row] if isinstance(row, dict) else []
    return out


def used_vault(folder):
    """Whether a worker called one of Anthorum's tools. Such an answer can change without any file changing."""
    calls = re.compile(r'"name":\s*"mcp__anthorum__|"type":\s*"mcp_tool_call"')
    return any(calls.search(log.read_text(encoding="utf-8", errors="replace")) for log in folder.glob("*.log"))


def ask_claude(text, cwd, write, args, log):
    server, mcp, tools = vault_server() if getattr(args, "vault", True) else None, [], []
    if server:
        mcp = ["--mcp-config", json.dumps({"mcpServers": {"anthorum": {"command": server[0], "args": server[1]}}})]
        tools = [f"mcp__anthorum__{t}" for t in (VAULT_WRITE if write else VAULT_READ)]
    env = {**clean_env(), "CLAUDE_CONFIG_DIR": str(Path.home() / ".claude-personal")}
    run = subprocess.run(
        ["claude", "-p", "--model", args.model or "sonnet", "--output-format", "stream-json", "--verbose",
         "--strict-mcp-config", *mcp,
         "--setting-sources", "project", "--settings", '{"disableAllHooks": true}', "--no-session-persistence",
         "--tools", "Read,Grep,Glob,Bash,Edit,Write" if write else "Read,Grep,Glob,Bash",
         "--permission-mode", "acceptEdits" if write else "dontAsk", "--allowedTools",
         *(WRITE if write else READ), *tools, *([f"Bash({args.check})"] if args.check else [])],
        input=text, cwd=cwd, env=env, capture_output=True, text=True, timeout=args.minutes * 60)
    log.write_text(run.stdout + run.stderr, encoding="utf-8")
    out = next((row for row in reversed(rows(run.stdout)) if "result" in row), None)
    if out is None:
        return False, (run.stdout + run.stderr).strip()[-REPLY:], 0
    used = out.get("usage", {})
    tokens = sum(used.get(k) or 0 for k in ("input_tokens", "output_tokens", "cache_creation_input_tokens",
                                            "cache_read_input_tokens"))
    return run.returncode == 0 and not out.get("is_error"), str(out.get("result", "")), tokens


def ask_codex(text, cwd, write, args, log):
    server, mcp = vault_server() if getattr(args, "vault", True) else None, []
    if server:  # nobody is there to approve a call, so exactly the listed tools are approved
        mine = {"command": server[0], "args": server[1], "enabled_tools": VAULT_WRITE if write else VAULT_READ,
                "default_tools_approval_mode": "approve"}
        mcp = [x for k, v in mine.items() for x in ("-c", f"mcp_servers.anthorum.{k}={json.dumps(v)}")]
    last = log.with_suffix(".last.txt")
    run = subprocess.run(
        ["codex", "exec", "--json", "--ephemeral", "-m", args.model or "gpt-6.1-terra",
         "--sandbox", "workspace-write" if write else "read-only", "-C", str(cwd), *mcp,
         "-o", str(last), "-"],
        input=text, env=clean_env(), capture_output=True, text=True, timeout=args.minutes * 60)
    log.write_text(run.stdout + run.stderr, encoding="utf-8")
    tokens = 0
    for row in rows(run.stdout):
        used = row.get("usage") or {}
        tokens += (used.get("input_tokens") or 0) + (used.get("output_tokens") or 0)
    if run.returncode == 0 and last.is_file():
        return True, last.read_text(encoding="utf-8"), tokens
    return False, (run.stdout + run.stderr).strip()[-REPLY:], tokens


def ask_local(text, cwd, write, args, log):
    body, left = [text], LOCAL_INPUT
    for name in args.files:
        content = (Path(cwd) / name).read_text(encoding="utf-8", errors="replace")
        if len(content) > left:
            return False, f"{name} is too long for the local model ({len(content)} characters, {left} left)", 0
        left -= len(content)
        body.append(f"=== {name}\n{content}")
    ask = json.dumps({"model": args.model or "gemma4:12b", "stream": False, "think": False,
                      "options": {"num_ctx": 16384, "temperature": 0},
                      "messages": [{"role": "user", "content": "\n\n".join(body)}]}).encode()
    try:
        with urllib.request.urlopen(urllib.request.Request(
                "http://localhost:11434/api/chat", data=ask, headers={"Content-Type": "application/json"}),
                timeout=args.minutes * 60) as reply:
            out = json.loads(reply.read())
    except OSError as error:
        return False, f"Ollama: {error}", 0
    log.write_text(json.dumps(out), encoding="utf-8")
    return True, out["message"]["content"], (out.get("prompt_eval_count") or 0) + (out.get("eval_count") or 0)


WORKERS = {"claude": ask_claude, "codex": ask_codex, "local": ask_local}


def order(to, now, resting):
    """The workers to ask, in order, without those that rest after a limit."""
    names = ["claude", "codex"] if to == "auto" else [to]
    return [n for n in names if to != "auto" or now - resting.get(n, 0) > PAUSE]


def ask(text, cwd, write, args, folder):
    """The first worker that is not at its limit: its name, success, answer and tokens."""
    file = HOME / "limits.json"
    resting = json.loads(file.read_text()) if file.is_file() else {}
    for name in order(args.to, time.time(), resting):
        log = folder / f"{name}-{len(list(folder.iterdir()))}.log"
        try:
            ok, answer, tokens = WORKERS[name](text, cwd, write, args, log)
        except subprocess.TimeoutExpired:
            return name, False, f"stopped after {args.minutes} minutes", 0
        except FileNotFoundError:
            print(f"{name} is not installed here", file=sys.stderr)
            continue
        if ok or not LIMIT.search(answer):
            return name, ok, answer, tokens
        print(f"{name} is at its limit: {answer[:200]}", file=sys.stderr)
        resting[name] = time.time()
        file.write_text(json.dumps(resting))
    return None, False, "every worker is at its limit", 0


def git(cwd, *words):
    return subprocess.run(["git", *words], cwd=cwd, capture_output=True, text=True, check=True,
                          timeout=GIT_SECONDS).stdout.strip()


def tree(branch, base=None):
    """A work tree of its own for [branch], from [base], the branch on GitHub or else main."""
    if not base:
        git(ROOT, "fetch", "-q", "origin", "main")
        known = subprocess.run(["git", "fetch", "-q", "origin", branch], cwd=ROOT, capture_output=True,
                               timeout=GIT_SECONDS).returncode == 0
        base = git(ROOT, "rev-parse", "FETCH_HEAD" if known else "origin/main")
    path = HOME / "trees" / re.sub(r"\W+", "-", branch)
    if path.exists():
        raise SystemExit(f"{path} is in use or left over: look at it, then `git worktree remove` it")
    git(ROOT, "worktree", "add", "-q", "--detach", str(path), base)
    return path


def checked(command, cwd, minutes):
    run = subprocess.Popen(command, shell=True, cwd=cwd, env=clean_env(), stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT, text=True, start_new_session=True)
    try:
        output = run.communicate(timeout=minutes * 60)[0]
    except subprocess.TimeoutExpired:
        os.killpg(run.pid, signal.SIGKILL)  # the shell and what it started
        return False, f"{run.communicate()[0].strip()}\nstopped after {minutes} minutes".strip()
    return run.returncode == 0, output.strip()


SECRET = re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----|\b(?:sk-[\w-]{20,}|gh[pousr]_\w{30,}|github_pat_\w{30,}|"
                    r"AKIA[0-9A-Z]{16}|eyJ[\w-]{20,}\.eyJ[\w-]{20,})")


def runs_of(text):
    """Every RUN words in a row of a text, without punctuation and case."""
    found = re.findall(r"\w+", text.lower())
    return {tuple(found[i:i + RUN]) for i in range(len(found) - RUN + 1)}


def added(cwd):
    """path -> [(line, text)] that the staged change adds, and the files git can't show as text."""
    lines, binary, path, at = {}, [], None, 0
    for row in git(cwd, "-c", "core.quotepath=off", "diff", "--cached", "--no-color", "--no-ext-diff", "--no-renames",
                   "-U0").split("\n"):
        if row.startswith("diff --git "):
            path = row.rsplit(" b/", 1)[-1]
            lines[path], at = [], 0
        elif row.startswith("Binary files ") and not row.endswith(" and /dev/null differ"):
            binary.append(path)
        elif hunk := re.match(r"@@ -\S+ \+(\d+)", row):
            at = int(hunk[1])
        elif at and row.startswith("+"):
            lines[path].append((at, row[1:]))
            at += 1
    return lines, binary


def together(cwd, begun):
    """Stages all that changed since the commit [begun], also what the worker committed itself, so that it is read
    and pushed as one commit. What changed."""
    git(cwd, "checkout", "-q", "--detach")  # a branch the worker made stays as it is
    git(cwd, "reset", "-q", "--soft", begun)
    git(cwd, "add", "-A")
    return git(cwd, "diff", "--cached", "--name-only")


def private(cwd, title):
    """What must not leave this computer unread: where in the staged change, and why. The repository is public, and
    the worker could read the owner's decisions and run any code. The text itself is not repeated."""
    lines, binary = added(cwd)
    bad = [f"{path}: a picture or another file that is not text" for path in binary]
    names, home, folder = public_files.private_names(), str(Path.home()), answers.memory()
    said = set()
    for note in (folder / "notes/records/fact").glob("*.typ") if folder else []:
        said |= runs_of(answers.read(note).get("statement", ""))
    # What the rules of the repository say already is no secret.
    known = runs_of(git(cwd, "show", "HEAD:AGENTS.md")) if (Path(cwd) / "AGENTS.md").is_file() else set()
    for path, new in {**lines, "the title": [(1, title)]}.items():
        if public_files.record(path):
            bad.append(f"{path}: a working record; it belongs in the vault")
        if sum(len(text) for _, text in new) > LARGE:
            bad.append(f"{path}: very large")
            continue
        for n, text in new:
            why = [what for _, what in public_files.faults(path, text, names)]
            if SECRET.search(text):
                why.append("a key or token")
            if len(home) > 5 and re.search(re.escape(home) + r"(?!\w)", text):
                why.append("the home folder of this computer")
            bad += [f"{path}:{n}: {what}" for what in why]
        # A sentence can run over several lines.
        if said and runs_of(" ".join(text for _, text in new)) & said - known:
            bad.append(f"{path}: words of a private decision")
    return bad


def log_run(at, worker, ok, tokens, write, seconds):
    """One line per run: what FAST.15 measures."""
    with (HOME / "runs.jsonl").open("a", encoding="utf-8") as runs:
        runs.write(json.dumps({"at": at, "worker": worker, "ok": ok, "tokens": tokens, "write": write,
                               "seconds": seconds}) + "\n")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("task", help="a task id of the board, or the task in words")
    ap.add_argument("--to", default="auto", choices=("auto", *WORKERS))
    ap.add_argument("--files", nargs="*", default=[])
    ap.add_argument("--branch", help="let the worker change files, then commit and push to this branch")
    ap.add_argument("--no-push", action="store_true", help="only commit to a new local branch, from the current commit")
    ap.add_argument("--check", help="command that must pass before the push")
    ap.add_argument("--title", help="first line of the commit; default: the start of the task")
    ap.add_argument("--model", help="with --to; default: sonnet, gpt-6.1-terra, gemma4:12b")
    ap.add_argument("--fresh", action="store_true", help="ask again, also when the vault has the answer")
    ap.add_argument("--minutes", type=int, default=20)
    args = ap.parse_args()
    if args.branch in ("main", "master") or (args.branch and args.to == "local"):
        ap.error("a worker never pushes to main, and the local model has no tools to edit with")
    if args.model and args.to == "auto":
        ap.error("--model needs --to")
    if args.branch and not args.check:
        ap.error("--branch needs --check: work without a check comes back unread")

    question = not args.branch and args.to != "local"
    if question and args.to == "auto" and not args.fresh and (known := answers.same(args.task, ROOT)):
        HOME.mkdir(parents=True, exist_ok=True)
        log_run(time.strftime("%Y%m%d-%H%M%S"), "vault", True, 0, False, 0)
        print(f"vault: known already, 0 tokens. --fresh asks again.\n{answers.show(known)}"[:REPLY])
        return 0

    folder = HOME / f"{time.strftime('%Y%m%d-%H%M%S')}-{os.getpid()}"
    folder.mkdir(parents=True, exist_ok=True)
    base = git(ROOT, "rev-parse", "HEAD") if args.no_push else None
    cwd = tree(args.branch, base) if args.branch else ROOT
    begun = git(cwd, "rev-parse", "HEAD")
    text = brief(args.task, args.files, bool(args.branch), args.check, args.to != "local")
    (folder / "brief.txt").write_text(text, encoding="utf-8")
    start = time.time()
    name, ok, answer, tokens = ask(text, cwd, bool(args.branch), args, folder)
    lines = []
    if ok and args.branch:
        ok, output = checked(args.check, cwd, args.minutes)
        if not ok:
            again = f"{text}\n\nYour first try is in the files. The check still fails:\n{output[-3000:]}"
            name, ok, answer, more = ask(again, cwd, True, args, folder)
            tokens += more
            if ok:
                ok, output = checked(args.check, cwd, args.minutes)
        (folder / "check.log").write_text(output, encoding="utf-8")
        lines.append(f"Check {'passed' if ok else 'FAILED'}: {args.check}")
        if not ok:
            lines += [output[-800:], f"The work is in {cwd}, not pushed."]
        elif not together(cwd, begun):
            lines.append("The worker changed nothing.")
            git(ROOT, "worktree", "remove", str(cwd))
        else:
            title = args.title or textwrap.shorten(args.task, 70)
            held = private(cwd, title)
            git(cwd, "commit", "-q", "-m", f"{title}\n\nWritten by {name}, checked with: {args.check}")
            keep, branch = args.no_push or held, args.branch
            if held and not args.no_push:
                branch += time.strftime("-unread-%H%M%S")  # never over a local branch that is there
            if keep:
                git(cwd, "branch", branch, "HEAD")
            else:
                git(cwd, "push", "-q", "origin", f"HEAD:refs/heads/{args.branch}")
            if held:
                ok = False
                lines += ["NOT PUSHED: this may be private. Read the change on the local branch; push it by hand when "
                          "it is fine, or repair it.", *held[:15]]
            lines += [f"{'Kept' if keep else 'Pushed'} {git(cwd, 'rev-parse', '--short', 'HEAD')} "
                      f"{'on' if keep else 'to'} {branch}",
                      git(cwd, "show", "--stat", "--format=", "HEAD")]
            git(ROOT, "worktree", "remove", str(cwd))
    elif args.branch:
        lines.append(f"Nothing pushed. The work tree is {cwd}")
    log_run(folder.name, name, ok, tokens, bool(args.branch), round(time.time() - start))
    if ok and question and not used_vault(folder) and answers.save(args.task, answer, name, ROOT):
        lines.append("Kept in the vault for the next time.")
    print(f"{name or 'nobody'}: {'done' if ok else 'FAILED'} in {time.time() - start:.0f} s, {tokens} tokens of its "
          f"own. Log: {folder}")
    print("\n".join(lines + [answer.strip()])[:REPLY])
    return 0 if ok else 3 if name is None else 1


if __name__ == "__main__":
    sys.exit(main())
