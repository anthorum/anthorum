#!/usr/bin/env python3
"""The roadmap syncs by itself: the vault board and the repository stay equal.

Runs on the owner's Mac every 15 minutes (docs/dev/roadmap-sync.md):

    python3 tool/roadmap_sync.py BOARD_NOTE.typ             # one pass
    python3 tool/roadmap_sync.py BOARD_NOTE.typ --dry-run   # say what a pass would do, change nothing
    python3 tool/roadmap_sync.py BOARD_NOTE.typ --keep FAST.30=vault   # settle a conflict (vault or repo)

Three boards are compared, task by task and field by field: the vault note, the
public copy on main, and the copy as it was when both last agreed. What changed
on main goes into the vault note; what changed in the vault goes into one pull
request, merged on a later pass once its checks are green. When both sides
changed the same field, nothing is written and the Mac says so.

Every pass also exports the owner's accepted decisions (export_decisions).

Only known fields of tasks that the public tracker names leave the vault. Other
tasks, other fields and new text around the tasks stay there.
"""
import argparse
import contextlib
import datetime
import fcntl
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time
import unicodedata
from pathlib import Path

import error_reports
import helper_name
import mac_workers
import roadmap
import vault_files
import work_log

REPO = "anthorum/anthorum"
BRANCH = roadmap.VAULT_BRANCH
TRACKER = "docs/plans/activity-plan.md"
COPY = "docs/roadmap/anthorum-roadmap-board.typ"
DECIDED = "berlogabob/TypstSeq"  # the id the vault knows this repository by
JOB = Path(os.environ.get("ANTHORUM_ROADMAP_JOB")
           or Path.home() / "Library/Application Support/org.anthorum.app/jobs/roadmap-sync")
QUIET = 300  # seconds without an edit before the note is read
BACKUPS = 30
MOST = 300  # seconds for one command: a hung one would keep the lock, and no later pass would run
READ_FROM = 4  # the hour from which the parts are read: the owner sleeps and needs no Claude
MANY = 5  # more missing tasks than this is a damaged note, not a clean-up

FIELDS = ("id", "text", "status", "tags", "priority", "scheduled", "due", "dependencies")
PROPERTIES = ("column", "parent", "exit", "open-items", "done-when", "files", "left")
COUNTED = "properties.open-items"  # made by roadmap.py, private tasks count in the vault only
LEFT = "properties.left"  # made by roadmap.py from the tracker; an agent's own words stay in the vault


class Stop(Exception):
    """Nothing may be written; the message says why."""


# --- the fields of a task -------------------------------------------------

def split(text):
    """`text` cut at its outermost commas."""
    parts, depth, start, i = [], 0, 0, 0
    while i < len(text):
        c = text[i]
        if c == '"':
            i += 1
            while i < len(text) and text[i] != '"':
                i += 2 if text[i] == "\\" else 1
        elif c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        elif c == "," and depth == 0:
            parts.append(text[start:i])
            start = i + 1
        i += 1
    parts.append(text[start:])
    return [p.strip() for p in parts if p.strip()]


def pairs(text):
    """The named values in `text`, in order, as written."""
    out = {}
    for part in split(text):
        m = re.match(r'(?:([A-Za-z_][\w-]*)|("(?:[^"\\]|\\.)*"))\s*:\s*(.*)\Z', part, re.S)
        name = m and (m[1] or json.loads(m[2]))
        if not m or name in out:
            raise Stop(f"a task has a part that can't be read: {part[:60]}")
        out[name] = m[3]
    return out


def fields(block):
    """Field name -> value as written; own fields are `properties.name`."""
    m = re.fullmatch(r"#tylog\.task\((.*)\)\n?", block, re.S)
    out = pairs(m[1])
    inner = out.pop("properties", None)
    if inner is not None and inner.strip() != "(:)":
        if not (inner.startswith("(") and inner.endswith(")")):
            raise Stop(f"the properties of {out.get('id')} can't be read")
        out.update({f"properties.{k}": v for k, v in pairs(inner[1:-1]).items()})
    return out


def write_block(values):
    lines = [f"  {k}: {v},\n" for k, v in values.items() if not k.startswith("properties.")]
    def key(name):
        return name if re.fullmatch(r"[A-Za-z_][\w-]*", name) else json.dumps(name, ensure_ascii=False)

    own = [f"{key(k.split('.', 1)[1])}: {v}" for k, v in values.items() if k.startswith("properties.")]
    if own:
        lines.append(f"  properties: ({', '.join(own)}{',' if len(own) > 1 else ''}),\n")
    return "#tylog.task(\n" + "".join(lines) + ")\n"


def items(value):
    return split(value[1:-1]) if value and value.startswith("(") else []


def listed(values):
    return f"({', '.join(values)}{',' if len(values) == 1 else ''})"


def meaning(value):
    """For comparing: a list is its items, whatever the spaces and last comma."""
    if value is None:
        return None
    return tuple(items(value)) or None if value.startswith("(") else value


def public_fields(values, shown):
    """What may leave the vault of one task, and the names of the fields held back."""
    out, held = {}, []
    for name, value in values.items():
        own = name.startswith("properties.")
        if name == "dependencies":
            keep = [d for d in items(value) if json.loads(d) in shown]
            if len(keep) < len(items(value)):
                held.append(name)
                value = listed(keep)
            if keep:
                out[name] = value
        elif name == "properties.parent" and value.strip('"') not in shown:
            held.append(name)
        elif name == "assignees" and not items(value):
            out[name] = value
        elif (name.split(".", 1)[1] in PROPERTIES) if own else name in FIELDS:
            out[name] = value
        else:
            held.append(name)
    return out, held


def same_task(a, b):
    return {k: meaning(v) for k, v in fields(a).items()} == {k: meaning(v) for k, v in fields(b).items()}


def blocks(board, where):
    found = {}
    for m in roadmap.TASK.finditer(board):
        tid = roadmap.field(m[0], "id")
        if not tid or tid in found:
            raise Stop(f"{where}: a task has no id" if not tid else f"{where}: {tid} is there twice")
        found[tid] = m[0]
    if len(found) != len(re.findall(r"^#tylog\.task\(", board, re.M)):
        raise Stop(f"{where}: some tasks can't be read")
    return found


# --- comparing ------------------------------------------------------------

class Result:
    def __init__(self, vault, copy, tracker, notes):
        self.vault, self.copy, self.tracker, self.notes = vault, copy, tracker, notes


def status(values):
    return json.loads(values.get("status", '"todo"'))


def reopened(tracker, tid):
    """The tracker with the one closed line of `tid` open again."""
    lines = tracker.split("\n")
    at = [n for n, (i, _, closed, _) in roadmap.tracker_items(tracker).items() if i == tid and closed]
    if len(at) != 1:
        raise Stop(f"{tid} was opened again in the vault, but the tracker has {len(at)} closed lines for it")
    lines[at[0]] = lines[at[0]].replace("- [x]", "- [ ]", 1)
    return "\n".join(lines)


def with_text_of(copy, before):
    """`copy` with the header of `before` and without lines that `before` lacks, and how many those are."""
    known = {line for line in roadmap.TASK.sub("", before).split("\n")}
    head = re.search(r"^= ", copy, re.M)
    old = re.search(r"^= ", before, re.M)
    if not head or not old:
        raise Stop("the board has no title line")
    out, held, at = [before[:old.start()]], 0, head.start()

    def text(part):
        nonlocal held
        keep = [line for line in part.split("\n") if line in known or not line.strip()]
        held += len(part.split("\n")) - len(keep)
        return "\n".join(keep)

    for m in roadmap.TASK.finditer(copy):
        out += [text(copy[at:m.start()]), m[0]]
        at = m.end()
    out.append(text(copy[at:]))
    return "".join(out), held


def compare(vault, copy, tracker, base=None, proposed=None, keep=None):
    """The three texts after a sync. `base` is the copy at the last sync, None the first time:
    then the vault decides, as with `roadmap.py sync`. `proposed` is what our own pull request
    says; finding that on main is no change by others. Raises Stop on a conflict."""
    keep, notes, conflicts = keep or {}, [], []
    first, old_tracker = base is None, tracker
    mine, theirs = blocks(vault, "vault board"), blocks(copy, "public copy")
    before = theirs if first else blocks(base, "last sync")
    offered = blocks(proposed, "own pull request") if proposed else {}
    in_tracker = {i[0] for i in roadmap.tracker_items(tracker).values()}
    shown = {t for t in {*in_tracker, *theirs}
             if t not in mine or "private" not in roadmap.tags(mine[t])}

    for tid, block in mine.items():
        if "private" in roadmap.tags(block) and (tid in theirs or tid in in_tracker):
            conflicts.append(f"{tid} is now private but is already public; take it out of the tracker first")
    gone = [t for t in before if t in theirs and t not in mine]
    if len(gone) > MANY and not first:
        raise Stop(f"{len(gone)} tasks are missing from the vault board; is the note damaged?")

    added = []
    for tid, block in theirs.items():
        c = fields(block)
        if tid not in mine:
            if status(c) not in roadmap.ENDED or tid not in before:
                added.append(block)
                if tid in before and not first:
                    notes.append(f"{tid} was deleted in the vault and is back; cancel it instead")
            continue
        if tid not in shown:
            continue
        full = fields(mine[tid])
        v, _ = public_fields(full, shown)
        b = fields(before[tid]) if tid in before else {}
        p = fields(offered[tid]) if tid in offered else {}
        new = dict(full)
        for name in {**b, **c, **v}:
            if name == COUNTED:
                continue
            if name == LEFT:
                # The tracker no longer says it: what came from there goes, an agent's own words stay.
                if b.get(name) and name not in c and v.get(name) == b[name]:
                    new.pop(name, None)
                continue
            if name == "status":
                was, now, own, ours = status(b) if b else None, status(c), status(v), status(p) if p else None
            else:
                was, now, own, ours = (meaning(x.get(name)) for x in (b, c, v, p))
            if now in (was, own) or (p and now == ours):
                continue
            if own != was:
                if name == "status" and (now in roadmap.ENDED) != (own in roadmap.ENDED):
                    if own in roadmap.ENDED:
                        continue
                elif keep.get(tid) == "vault":
                    continue
                elif keep.get(tid) != "repo":
                    conflicts.append(f"{tid}: {name} changed in the vault and in the repository")
                    continue
            elif name in full and name not in v and name != "dependencies":
                conflicts.append(f"{tid}: {name} is set in the repository, and to something private in the vault")
                continue
            private = [d for d in items(full.get(name)) if json.loads(d) not in shown] if name == "dependencies" else []
            if private:
                new[name] = listed([*items(c.get(name)), *private])
            elif name in c:
                new[name] = c[name]
            else:
                new.pop(name, None)
        if new != full:
            vault = vault.replace(mine[tid], write_block(new), 1)
        elif not first and status(v) not in roadmap.ENDED and b and status(b) in roadmap.ENDED and status(c) in roadmap.ENDED:
            if tid in in_tracker:
                tracker = reopened(tracker, tid)
    if conflicts:
        raise Stop("; ".join(conflicts))

    for block in added:
        at = roadmap.section_end(vault, roadmap.goal_of(block))
        vault = vault[:at].rstrip("\n") + "\n\n" + block + ("\n" + vault[at:] if vault[at:] else "")
    vault, tracker, unknown = roadmap.merge(vault, tracker)
    notes += [f"needs a tracker id, stays in the vault until then: {text} ({tid})" for tid, text in unknown]
    if hint := roadmap.too_many(vault):
        notes.append(hint)

    result, extra = with_text_of(roadmap.public(vault, tracker), copy)
    for tid, block in blocks(result, "new copy").items():
        if roadmap.is_goal(tid) and tid not in shown:
            notes.append(f"{tid} is a new goal and stays in the vault until a session adds it by hand")
            result = result.replace(block, "", 1)
    if extra:
        notes.append(f"{extra} new lines around the tasks stay in the vault")
    for tid, block in blocks(result, "new copy").items():
        out, held = public_fields(fields(block), shown)
        if held:
            notes.append(f"{tid}: {', '.join(held)} stays in the vault")
            result = result.replace(block, write_block(out), 1)
    result = roadmap.public(result, tracker)
    # The same task in another layout is no change: keep the text of main.
    for tid, block in blocks(result, "new copy").items():
        if tid in theirs and block != theirs[tid] and same_task(block, theirs[tid]):
            result = result.replace(block, theirs[tid], 1)
    again, same, _ = roadmap.merge(result, tracker)
    if (roadmap.public(again, same), same) != (result, tracker):
        raise Stop("the new copy and the tracker would not agree")
    leaks(vault, result + tracker, copy + old_tracker, shown)
    return Result(vault, result, tracker, notes)


def leaks(vault, after, before, shown):
    """The last look before anything leaves: no private task by id or by its words."""
    for tid, block in blocks(vault, "vault board").items():
        if tid in shown:
            continue
        for what in (tid, roadmap.field(block, "text") or ""):
            for form in {what, roadmap.quote(what)}:
                if len(form) > 3 and form in after and form not in before:
                    raise Stop(f"a private task would leave the vault: {tid}")


# --- one pass on the Mac --------------------------------------------------

def run(*words, cwd=None):
    try:
        done = subprocess.run(words, cwd=cwd, capture_output=True, text=True, timeout=MOST)
    except subprocess.TimeoutExpired:
        raise RuntimeError(f"{' '.join(words[:4])}: no answer within {MOST} seconds") from None
    if done.returncode:
        raise RuntimeError(f"{' '.join(words[:4])}: {(done.stderr or done.stdout).strip()[-400:]}")
    return done.stdout.strip()


def api(path, *words):
    out = run("gh", "api", f"repos/{REPO}/{path}", *words)
    return json.loads(out) if out else None


def checkout():
    """The job's own small checkout, at main."""
    repo = JOB / "repo"
    if not (repo / ".git").exists():
        run("git", "clone", "-q", "--depth", "1", "--filter=blob:none", "--sparse",
            f"https://github.com/{REPO}.git", str(repo))
        run("git", "config", "credential.https://github.com.helper", "!gh auth git-credential", cwd=repo)
        run("git", "sparse-checkout", "set", "tool", "docs/plans", "docs/roadmap", cwd=repo)
    run("git", "fetch", "-q", "--depth", "1", "origin", "main", cwd=repo)
    run("git", "checkout", "-q", "-f", "--detach", "FETCH_HEAD", cwd=repo)
    return repo


def verdict(checks):
    """`green`, `red` or `wait` from the check runs of a commit."""
    last = {}
    for c in sorted(checks, key=lambda c: c["id"]):
        last[c["name"]] = c
    if any(c["conclusion"] in ("failure", "timed_out", "action_required") for c in last.values()):
        return "red"
    if "test" not in last or any(c["status"] != "completed" for c in last.values()):
        return "wait"
    return "green" if last["test"]["conclusion"] == "success" else "red"


def changed_ids(old, new):
    a, b = blocks(old, "old"), blocks(new, "new")
    return [t for t in b if a.get(t) != b[t] and not (
        t in a and {**fields(a[t]), COUNTED: ""} == {**fields(b[t]), COUNTED: ""})]


save = vault_files.write_text


def read(path):
    with open(path, encoding="utf-8", newline="") as f:
        return f.read()


def write_vault(note, before, after):
    folder = JOB / "backups"
    folder.mkdir(exist_ok=True)
    save(folder / time.strftime("%Y%m%d-%H%M%S.typ"), before)
    for old in sorted(folder.glob("*.typ"))[:-BACKUPS]:
        old.unlink()
    if read(note) != before:
        raise Stop("the note changed during the pass; next time")
    # First the mark: one about a text that was never written harms nobody.
    mark_program_write(note, before, after)
    save(note, after)


def mark_program_write(note, before, after):
    """Tells the app that no person wrote this text, so its sync asks nobody about it
    (program_writes.dart). Without the mark it asks, so a failure stops nothing."""
    vault = vault_files.vault_of(note)
    if not vault:
        return
    now = datetime.datetime.now(datetime.timezone.utc)
    row = {"at": now.isoformat(timespec="milliseconds").replace("+00:00", "Z"),
           "path": unicodedata.normalize("NFC", note.resolve().relative_to(Path(vault).resolve()).as_posix()),
           "from": hashlib.sha256(before.encode()).hexdigest(),
           "to": hashlib.sha256(after.encode()).hexdigest(), "by": "roadmap-sync"}
    file = Path(vault) / "_system" / "program-writes" / f"{now:%Y-%m}.jsonl"
    try:
        file.parent.mkdir(parents=True, exist_ok=True)
        with open(file, "a", encoding="utf-8") as out:
            out.write(json.dumps(row, ensure_ascii=False) + "\n")
    except OSError as error:
        print(f"no mark for the app's sync: {error}", file=sys.stderr)


def merge_when_green(number):
    """GitHub merges at once when the checks pass. Waiting for our next pass, the
    roadmap on main has often changed again and the pull request conflicts."""
    try:
        run("gh", "pr", "merge", str(number), "--auto", "--squash", "--repo", REPO)
    except RuntimeError as error:
        print("  ", f"no auto-merge, a later pass merges it: {error}")


def with_lists(board):
    """The board file's columns as the three lists; None when it has them. Todo stays in front: the app
    puts a new task there, and it leaves when it has a tracker id. Columns of the owner's own stay."""
    columns = board.get("columns") if isinstance(board.get("columns"), dict) else {}
    values = columns.get("values") if isinstance(columns.get("values"), list) else []
    if set(roadmap.LISTS) <= set(values):
        return None
    old = {"ideas", "backlog", "todo", "doing", "review", "done", *roadmap.LISTS}
    values = ["todo", *roadmap.LISTS, *(v for v in values if v not in old), "done"]
    return {**board, "columns": {**columns, "values": values}}


def show_lists(note):
    """Gives the app's board of the note the columns Now, Next and Later, once."""
    file = note.parent.parent / "boards" / f"{note.stem}.board.json"
    if not file.is_file():
        return None
    before = read(file)
    try:
        board = json.loads(before)
    except ValueError:
        return "the board file can't be read, its columns stay as they are"
    after = with_lists(board) if isinstance(board, dict) else None
    if after is None:
        return None
    folder = JOB / "backups"
    folder.mkdir(exist_ok=True)
    save(folder / time.strftime("%Y%m%d-%H%M%S.board.json"), before)
    if read(file) != before:
        return "the board file changed during the pass; its columns wait for the next one"
    vault_files.write_json(file, after)
    return "the board has the columns Now, Next and Later"


def publish(repo, result):
    """Our pull request with this copy and tracker."""
    old = read(repo / COPY)
    ids = changed_ids(old, result.copy)
    names = ", ".join(ids[:6]) + (f" and {len(ids) - 6} more" if len(ids) > 6 else "")
    save(repo / COPY, result.copy)
    save(repo / TRACKER, result.tracker)
    run(sys.executable, "tool/roadmap.py", "check", cwd=repo)
    title = f"Roadmap: changes from the vault board{f' ({names})' if names else ''}"
    run("git", "commit", "-q", "-m", title, "--", COPY, TRACKER, cwd=repo)
    run("git", "push", "-q", "--force", "origin", f"HEAD:refs/heads/{BRANCH}", cwd=repo)
    save(JOB / "proposed.typ", result.copy)
    owner = REPO.split("/")[0]
    pulls = api(f"pulls?state=open&head={owner}:{BRANCH}")
    if not pulls:
        body = ("The owner's vault board changed. This brings the public copy and the tracker in line "
                "(`tool/roadmap_sync.py`, runs on the Mac and merges this when the checks are green).")
        pulls = [api("pulls", "-f", f"title={title}", "-f", f"head={BRANCH}", "-f", "base=main", "-f", f"body={body}")]
    merge_when_green(pulls[0]["number"])
    return f"pull request sent: {names or 'order or text'}"


def one_pass(note, keep, dry):
    # macOS holds the first look into Documents until somebody clicks Allow,
    # also after an update of Python.
    waiting = threading.Timer(60, tell, ["Click Allow for Python and the Documents folder, the sync waits for it"])
    waiting.daemon = True
    waiting.start()
    try:
        there = note.is_file() and bool(read(note))
    finally:
        waiting.cancel()
    if not there:
        raise Stop(f"no board note at {note}")
    if vault := vault_files.vault_of(note):
        try:
            vault_files.check_format(vault, fresh=True)
        except vault_files.NewerVault as newer:
            raise Stop(str(newer)) from None
    if time.time() - note.stat().st_mtime < QUIET and not dry:
        return "the note was edited just now; next time", []
    repo = checkout()
    # The note may call the helper by its new name; the public copy has the old one.
    page = read(note)
    vault, copy, tracker = helper_name.old_names(page), read(repo / COPY), read(repo / TRACKER)
    base, proposed = JOB / "base.typ", JOB / "proposed.typ"
    result = compare(vault, copy, tracker, read(base) if base.exists() else None,
                     read(proposed) if proposed.exists() else None, keep)
    ahead = (result.copy, result.tracker) != (copy, tracker)
    if dry:
        return (f"would change {len(changed_ids(vault, result.vault))} tasks in the vault and "
                f"{len(changed_ids(copy, result.copy))} on GitHub: "
                f"{', '.join(changed_ids(copy, result.copy)[:20]) or '-'}"), result.notes
    if result.vault != vault:
        write_vault(note, page, helper_name.like(page, result.vault))
    # The vault now holds everything main says, so this is what both agreed on.
    save(base, copy)
    done = [] if result.vault == vault else [f"vault note updated: {', '.join(changed_ids(vault, result.vault)[:12]) or 'counts'}"]
    if said := show_lists(note):
        done.append(said)

    owner = REPO.split("/")[0]
    pulls = api(f"pulls?state=open&head={owner}:{BRANCH}")
    if pulls:
        pull = pulls[0]
        if not ahead:
            api(f"pulls/{pull['number']}", "-X", "PATCH", "-f", "state=closed")
            return "; ".join([*done, f"closed pull request {pull['number']}, nothing left in it"]), result.notes
        sha = pull["head"]["sha"]
        state = verdict(api(f"commits/{sha}/check-runs?per_page=100")["check_runs"])
        if state == "green":
            try:
                api(f"pulls/{pull['number']}/merge", "-X", "PUT", "-f", "merge_method=squash", "-f", f"sha={sha}")
                return "; ".join([*done, f"merged pull request {pull['number']}"]), result.notes
            except RuntimeError:
                pass  # main moved under it: send it again below
        elif state == "wait":
            return "; ".join([*done, f"pull request {pull['number']} waits for its checks"]), result.notes
        elif proposed.exists() and read(proposed) == result.copy:
            raise Stop(f"the checks of pull request {pull['number']} failed")
    if ahead:
        done.append(publish(repo, result))
    else:
        proposed.unlink(missing_ok=True)
    return "; ".join(done) or "equal", result.notes


def development_note(note):
    """The day's development note in the same vault. A failure never stops the sync; the next pass tries again."""
    vault, board = vault_files.vault_of(note), JOB / "repo" / COPY
    if not vault or not board.is_file():
        return []
    try:
        said = work_log.one_pass(Path(vault), JOB, read(board))
    except Exception as error:  # whatever it is, the roadmap goes on
        said = f"no development note: {error}"
    return [said] if said else []


def workers_note():
    """Are the Mac's workers those of the installed app? A failure never stops the sync."""
    try:
        said = mac_workers.one_pass(JOB, run)
    except Exception as error:  # whatever it is, the roadmap goes on
        said = f"workers not checked: {error}"
    return [said] if said else []


def private_origin(folder):
    """Does git push from this folder to one place, and does GitHub say that it is private?
    Whatever is unknown counts as public."""
    try:
        urls = run("git", "remote", "get-url", "--push", "--all", "origin", cwd=folder).split("\n")
        at = len(urls) == 1 and re.fullmatch(
            r"(?:https://(?:[^@/]+@)?github\.com/|git@github\.com:|ssh://git@github\.com/)"
            r"([\w.-]+/[\w.-]+?)(?:\.git)?/?", urls[0])
        return bool(at) and json.loads(run("gh", "api", f"repos/{at[1]}"))["private"] is True
    except (RuntimeError, OSError, ValueError, KeyError, TypeError):
        return False


def export_decisions(note):
    """The accepted decisions, copied to JOB/decisions and, when that is a checkout of a private
    repository, pushed. The log gets counts only. A failure never stops the sync."""
    vault = vault_files.vault_of(note)
    if not vault:
        return []
    folder, step = JOB / "decisions", "the export"
    try:
        program = shutil.which("anthorum") or str(Path.home() / ".local/bin/anthorum")
        out = run(program, "facts", str(vault), "export", str(folder), "--repo", DECIDED)
        count = re.search(r"^\d+ decisions copied(?:; \d+ private, kept)?\Z", out, re.M)
        said = count[0] if count else "decisions exported"
        step = "git"
        if not (folder / ".git").exists() or not run("git", "remote", cwd=folder):
            return [said]
        if not private_origin(folder):
            return [f"{said}; not pushed, the repository is not known to be private"]
        git = ("git", "-c", "credential.https://github.com.helper=!gh auth git-credential")
        run("git", "add", "-A", cwd=folder)
        if run("git", "status", "--porcelain", cwd=folder):
            run("git", "commit", "-q", "-m", said, cwd=folder)
        # Also a commit that an earlier pass could not push.
        if run("git", "rev-list", "--count", "HEAD", "--not", "--remotes=origin", cwd=folder) == "0":
            return [said]
        if run("git", "for-each-ref", "refs/remotes/origin", cwd=folder):
            try:
                run(*git, "pull", "-q", "--rebase", cwd=folder)  # a session may have pushed a proposal
            except RuntimeError:
                with contextlib.suppress(RuntimeError):
                    run("git", "rebase", "--abort", cwd=folder)
                raise
        run(*git, "push", "-q", "-u", "origin", "HEAD", cwd=folder)
        return [f"{said}; pushed"]
    except Exception as error:  # whatever it is, the roadmap goes on; its words may quote a decision
        return [f"decisions: {step} failed ({type(error).__name__})"]


def read_parts(now=None):
    """Once a day, from 4 in the morning: starts the reading of how the parts work together (tool/parts_check.py), in a
    full checkout of its own. It can take an hour or two, so this job does not wait for it. A failure never stops the sync."""
    now = now or datetime.datetime.now()
    if now.hour < READ_FROM:
        return []
    try:
        import parts_check  # it uses this file
        if not parts_check.may_start(parts_check.load(), now.date().isoformat(), now.timestamp()) or not (lock := parts_check.running()):
            return []
        with lock:  # nobody reads the checkout while it changes
            repo = JOB / "parts"
            if not (repo / ".git").exists():
                shutil.rmtree(repo, ignore_errors=True)
                run("git", "clone", "-q", "--single-branch", "--branch", "main", f"https://github.com/{REPO}.git", str(repo))
            run("git", "fetch", "-q", "origin", "main", cwd=repo)
            run("git", "checkout", "-q", "-f", "--detach", "FETCH_HEAD", cwd=repo)
        # launchd stops what is left of its job; a session of its own stays. Its PATH knows neither
        # Claude (~/.local/bin) nor Codex (beside the node of nvm, the newest first). They go in front: an old
        # Codex of Homebrew can't use today's model.
        nodes = sorted(Path.home().glob(".nvm/versions/node/*/bin/codex"), key=lambda p: p.stat().st_mtime, reverse=True)
        path = ":".join([*(str(p.parent) for p in nodes), str(Path.home() / ".local/bin"), os.environ.get("PATH", "")])
        log = Path.home() / "Library/Logs/Anthorum/parts-check.log"
        log.parent.mkdir(parents=True, exist_ok=True)
        with open(log, "a", encoding="utf-8") as out:
            subprocess.Popen([sys.executable, str(repo / "tool/parts_check.py"), "daily"], cwd=repo, stdin=subprocess.DEVNULL,
                             stdout=out, stderr=out, env={**os.environ, "PATH": path}, start_new_session=True)
        return ["the reading of the parts started"]
    except Exception as error:  # whatever it is, the roadmap goes on
        return [f"the parts are not read: {error}"]


def old_reports():
    """Clears testers' error reports of more than 90 days. A failure never stops the sync."""
    try:
        gone = error_reports.tidy(error_reports.FOLDER)
    except Exception as error:  # whatever it is, the roadmap goes on
        return [f"old error reports not cleared: {error}"]
    return [f"cleared {gone} old error reports"] if gone else []


def tell(message):
    """A notification on the Mac."""
    script = f"display notification {json.dumps(message[:200], ensure_ascii=False)} with title \"Roadmap sync\""
    with contextlib.suppress(OSError, subprocess.TimeoutExpired):
        subprocess.run(["osascript", "-e", script], capture_output=True, timeout=30)


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("note", type=Path)
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--keep", action="append", default=[], metavar="ID=vault|repo")
    args = ap.parse_args(argv)
    keep = dict(k.split("=", 1) for k in args.keep)
    if set(keep.values()) - {"vault", "repo"}:
        ap.error("--keep takes ID=vault or ID=repo")
    JOB.mkdir(parents=True, exist_ok=True)
    lock = open(JOB / "lock", "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        print("another pass is running")
        return 0
    file = JOB / "state.json"
    old = json.loads(read(file)) if file.exists() else {}
    notes, stopped = [], None
    try:
        said, notes = one_pass(args.note, keep, args.dry_run)
    except (Stop, RuntimeError) as error:
        said = stopped = str(error)
    if not args.dry_run:
        notes = [*notes, *export_decisions(args.note), *development_note(args.note),
                 *workers_note(), *old_reports(), *read_parts()]
    now = time.strftime("%Y-%m-%d %H:%M")
    print(now, "STOPPED:" if stopped else "", said)
    for note in notes:
        print("  ", note)
    if args.dry_run:
        return 1 if stopped else 0
    # A failed connection is only worth a message when it lasts.
    count = old.get("failed", 0) + 1 if stopped else 0
    told = old.get("told") if stopped else None
    if count >= 2 and stopped != told:
        tell(stopped)
        told = stopped
    save(file, json.dumps({"at": now, "said": said, "failed": count, "notes": notes, "told": told},
                          ensure_ascii=False, indent=1))
    return 1 if stopped else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
