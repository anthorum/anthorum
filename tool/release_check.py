#!/usr/bin/env python3
# Feature: ci
"""Before a release: did something that follows the app fall behind?

    python3 tool/release_check.py              # every night: commands and agent tools stop it, the rest is said
    python3 tool/release_check.py --release    # before a release: everything below stops it
    python3 tool/release_check.py --fix        # run every update that a script can do, then check

It compares with the newest version tag. `mac_release.py` runs it before the tag,
`release.yml` before anything is published; a failure at night opens the issue
that `tool/brief.py` names.

- Commands and agent tools: `doors_test.dart` lets a feature go without one
  when it names the task that adds it (`missing: FAST.35`). Such a gap may wait,
  but not go out unseen: one that is new since the last version stops the
  release. A new reason without a task (`by design: ...`) is only printed.
- The guide: a feature whose code changed by LAGS lines or more, while its
  chapters (`guides` in design/features.json) kept every word.
- The FigCraft file: frames in design/figcraft/rebuild-queue.txt.
- The website and the tutorial in the market: do they show the last version?
- The packages on Typst Universe: `tool/universe.py check`.
- The extensions for VS Code and Zed: files changed and the version did not, or
  a store shows an older one than the last version of Anthorum had.
- The plan: were its open tasks read beside the code since the last version
  (tool/plan_check.py)?
- On the owner's Mac: does the job that syncs the roadmap still run?

The agent skill and the website's extension pages are held in every pull
request (test_release_check.py), the generated lists by their own tests.

A line in a commit message since the last version lets one thing wait, and is
printed: `May wait: guide of vaults, only moved to another file`.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DOORS = "packages/anthorum_core/test/agents/doors_test.dart"
TEXT = r"((?:\s*(?:'(?:[^'\\]|\\.)*'|\"(?:[^\"\\]|\\.)*\"))+)"

FEATURES = "design/features.json"
QUEUE = "design/figcraft/rebuild-queue.txt"
DESIGN = "design/figcraft/anthorum-screens.figcraft"
PLAN = "docs/roadmap/plan-check.json"
LAGS = 100
STRICT = (0, 54)  # releases after this version wait for all of it; before, it is only said
ROADMAP_PAGE = "https://anthorum.org/roadmap/"
MARKET = "https://raw.githubusercontent.com/anthorum/market/main/index.json"
# folder -> (what people call it, the file with its version, files where `--fix` raises it)
EXTENSIONS = {
    "editors/vscode": ("VS Code extension", "package.json", ("package.json", "package-lock.json")),
    "editors/zed": ("Zed extension", "extension.toml", ("extension.toml", "Cargo.toml", "Cargo.lock")),
}
VERSION = re.compile(r'^((?:  )?"?version"?(?: =|:) )"(\d+\.\d+\.\d+)"', re.M)
# The VS Code Marketplace has no plain address for a version; both get the same file.
OPEN_VSX = "https://open-vsx.org/api/anthorum/anthorum"
ZED_LIST = "https://raw.githubusercontent.com/zed-industries/extensions/main/extensions.toml"
JOB = Path.home() / "Library/Application Support/org.anthorum.app/jobs/roadmap-sync/state.json"
FIGCRAFT = "/Applications/FigCraft.app/Contents/MacOS/FigCraft"


def git(*args):
    return subprocess.run(["git", *args], cwd=ROOT, check=True, capture_output=True, encoding="utf-8").stdout


def gaps(source):
    """(feature, "command" or "agent tool") -> why it has none, from the text of doors_test.dart."""
    consts = dict(re.findall(r"^const (_\w+) = '([^']*)';", source, re.M))
    found = {}
    for part in re.split(r"^  _feature\(", source, flags=re.M)[1:]:
        part = part.split("\n];")[0]
        name = re.match(r"\s*'((?:[^'\\]|\\.)*)'", part)
        for key, door in (("noCli", "command"), ("noMcp", "agent tool")):
            if m := re.search(rf"\b{key}:(?:{TEXT}|\s*(_\w+))", part):
                words = consts[m[2]] if m[2] else "".join(
                    a or b for a, b in re.findall(r"'((?:[^'\\]|\\.)*)'|\"((?:[^\"\\]|\\.)*)\"", m[1]))
                found[name[1], door] = words
    return found


def doors(old, new):
    """What stops the release, and what is only said."""
    before, faults, said = gaps(old), [], []
    now = gaps(new)
    for (name, door), why in now.items():
        if before.get((name, door)) == why:
            continue
        # A gap that was open at the last version, under another task or name of the same task, is not new.
        if why.startswith("missing"):
            if not before.get((name, door), "").startswith("missing"):
                faults.append(f"{name}: no {door} yet ({why}). Add it, or decide that it has none and why")
        else:
            said.append(f"{name}: no {door}, {why}")
    waiting = sum(1 for key, why in now.items() if why.startswith("missing") and key in before)
    if waiting:
        said.append(f"{waiting} older gaps wait for their task")
    return faults, said


def chapter(text, heading):
    """The text under a heading of a guide, up to the next one of its level or above; None without it."""
    found = re.search(rf"^(#+) {re.escape(heading)}\s*$", text, re.M)
    if not found:
        return None
    rest = text[found.end():]
    end = re.search(rf"^#{{1,{len(found[1])}}} ", rest, re.M)
    return rest[:end.start()] if end else rest


def lagging(features, changed, old, new):
    """Features whose code changed a lot and whose guides did not: (behind, without a guide).

    changed: file -> lines added and removed; old and new: path -> text of a guide, or None.
    """
    lines = {}
    for file, count in changed.items():
        fits = [(len(f), name) for name, feature in features.items() for f in feature.get("files", [])
                if file == f or (f.endswith("/") and file.startswith(f))]
        if fits:
            name = max(fits)[1]
            lines[name] = lines.get(name, 0) + count

    def same(guide):
        path, _, heading = guide.partition("#")
        before, now = old(path) or "", new(path) or ""
        return chapter(before, heading) == chapter(now, heading) if heading else before == now

    behind, bare = [], []
    for name, count in sorted(lines.items(), key=lambda x: -x[1]):
        guides = features[name].get("guides", [])
        if count < LAGS or features[name].get("group") == "shared":  # its guides are for developers
            continue
        if not guides:
            if features[name].get("surfaces"):
                bare.append(name)
        elif all(same(g) for g in guides):
            behind.append((f"guide of {name}", f"{count} changed lines, not a word in {', '.join(guides)}"))
    return behind, bare


def guides(last):
    changed = {}
    for line in git("diff", "--numstat", "--no-renames", last, "HEAD", "--", "lib", "packages").splitlines():
        added, removed, file = line.split("\t")
        if added != "-" and "/test/" not in file:
            changed[file] = int(added) + int(removed)
    there = set(git("ls-tree", "-r", "--name-only", last, "--", "docs", "USER_MANUAL.md").splitlines())
    return lagging(
        json.loads((ROOT / FEATURES).read_text(encoding="utf-8"))["features"], changed,
        lambda path: git("show", f"{last}:{path}") if path in there else None,
        lambda path: (ROOT / path).read_text(encoding="utf-8") if (ROOT / path).exists() else None)


def frames(queue):
    waiting = [x for x in queue.splitlines() if x and not x.startswith("#")]
    return [("design file", f"{len(waiting)} frames of the saved FigCraft file are missing or old; "
             "on the Mac: python3 tool/release_check.py --fix")] if waiting else []


def plan(last):
    """Was the plan read beside the code after [last]?"""
    path = ROOT / PLAN
    at = json.loads(path.read_text(encoding="utf-8")).get("round") if path.exists() else None
    if at and subprocess.run(["git", "merge-base", "--is-ancestor", at, last], cwd=ROOT,
                             capture_output=True).returncode == 1:
        return []
    return [("plan", f"its open tasks were not read beside the code since {last}; on the Mac: python3 tool/plan_check.py")]


def fetch(url):
    for wait in (2, 5, 0):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "release-check"}),
                                        timeout=30) as answer:
                return answer.read().decode("utf-8")
        except OSError as error:
            why = error
            time.sleep(wait)
    raise why


def outside(last, tree, get=fetch):
    """The website and the tutorial against the last version. A server that is down stops nothing."""
    behind, said = [], []
    version = re.match(r"v([\d.]+)", last)[1]
    try:
        if version not in re.findall(r"\d+\.\d+\.\d+", get(ROADMAP_PAGE)):
            behind.append(("website", f"{ROADMAP_PAGE} does not name {version}: run the workflow site.yml"))
    except OSError as error:
        said.append(f"website not checked: {error}")
    try:
        packs = json.loads(get(MARKET))["entries"]
        if tree not in [p.get("sourceTree") for p in packs if p["id"] == "anthorum-tutorial"]:
            behind.append(("tutorial", f"the market has not the one of {version}: run tutorial.yml in anthorum/market"))
    except (OSError, ValueError, KeyError) as error:
        said.append(f"tutorial not checked: {error}")
    return behind, said


def version_at(commit, folder):
    """The version of an editor extension at [commit]; None before it was there."""
    path = f"{folder}/{EXTENSIONS[folder][1]}"
    found = git("ls-tree", "--name-only", commit, "--", path)
    return VERSION.search(git("show", f"{commit}:{path}"))[2] if found else None


def raised(last, version=version_at):
    """Folders of editor extensions that changed since [last] under the same version."""
    return [folder for folder in EXTENSIONS if version(last, folder) and version(last, folder) == version("HEAD", folder)
            and any("/test/" not in f for f in git("diff", "--name-only", last, "HEAD", "--", folder).splitlines())]


def in_stores(last, version=version_at, get=fetch):
    """Do the stores have the extensions as they were at [last]? One that is in no store yet is only said."""
    behind, said = [], []
    for folder, look in (
        ("editors/vscode", lambda: json.loads(get(OPEN_VSX)).get("version")),
        ("editors/zed", lambda: (re.search(r'^\[anthorum-lsp\][^\[]*?^version = "(.*)"', get(ZED_LIST), re.M) or [None, None])[1]),
    ):
        name, was = EXTENSIONS[folder][0], version(last, folder)
        try:
            shown = look()
        except urllib.error.HTTPError as error:
            if error.code != 404:
                said.append(f"{name} not checked: {error}")
                continue
            shown = None
        except (OSError, ValueError) as error:
            said.append(f"{name} not checked: {error}")
            continue
        if shown is None:
            said.append(f"{name}: in no store yet (LSP.21)")
        elif was and shown not in (was, version("HEAD", folder)):
            behind.append((name, f"the store shows {shown}, {last} had {was}: publish it (docs/dev/facts.md)"))
    return behind, said


def raise_version(folder):
    """0.1.2 -> 0.1.3 in every file that says it."""
    old = version_at("HEAD", folder)
    new = re.sub(r"\d+$", lambda m: str(int(m[0]) + 1), old)
    for name in EXTENSIONS[folder][2]:
        path = ROOT / folder / name
        text = path.read_text(encoding="utf-8")
        if name == "Cargo.lock":
            text = text.replace(f'name = "anthorum-lsp"\nversion = "{old}"', f'name = "anthorum-lsp"\nversion = "{new}"')
        elif name == "package-lock.json":  # its own version stands twice at the top
            text = text.replace(f'"version": "{old}"', f'"version": "{new}"', 2)
        else:
            text = VERSION.sub(lambda m: f'{m[1]}"{new}"', text, count=1)
        path.write_text(text, encoding="utf-8", newline="\n")
    print(f"+ {folder}: {old} -> {new}")


def universe():
    tool = ROOT / "tool/universe.py"
    if not tool.exists():
        return []
    done = subprocess.run([sys.executable, str(tool), "check"], cwd=ROOT, capture_output=True, encoding="utf-8")
    return [("Typst packages", (done.stdout + done.stderr).strip()[-400:])] if done.returncode else []


def job(state, now):
    """The Mac's roadmap job can't warn when it doesn't start at all: it was off for two days unseen."""
    if not state.exists():
        return []  # not the owner's Mac
    hours = (now - state.stat().st_mtime) / 3600
    return [("roadmap job", f"last ran {hours:.0f} hours ago: read ~/Library/Logs/Anthorum/roadmap-sync.log")
            ] if hours > 3 else []


def too_soon(last_time, now, waiting):
    """A version a day is more than one person can try: say so when built tasks still wait for a device (WT.11)."""
    days = (now - last_time) / 86400
    if days >= 3 or not waiting:
        return []
    return [f"the last version is {days:.1f} days old and {len(waiting)} built tasks wait for a check on a device "
            f"({', '.join(waiting[:6])}{', ...' if len(waiting) > 6 else ''}): try those first, or say why this version can't wait"]


def waiting_checks():
    """The built tasks that wait for a check, as tool/roadmap.py status lists them."""
    import importlib.util
    spec = importlib.util.spec_from_file_location("roadmap", Path(__file__).with_name("roadmap.py"))
    roadmap = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(roadmap)
    try:
        return roadmap.waiting_checks(roadmap.helper_name.old_names(roadmap.COPY.read_text(encoding="utf-8")), roadmap.TRACKER.read_text(encoding="utf-8"))
    except OSError:
        return []


def let_wait(behind, messages):
    """Takes out what a commit message lets wait: (still behind, what is said of the others)."""
    reasons = {m[1].strip().lower(): m[2].strip()
               for m in re.finditer(r"^May wait: ([^,\n]+), *(\S.*)$", messages, re.M)}
    return ([(name, why) for name, why in behind if name.lower() not in reasons],
            [f"{name} waits: {reasons[name.lower()]}" for name, _ in behind if name.lower() in reasons])


def figcraft():
    """Builds the saved design file again (Mac). FigCraft is started for it and ended after it."""
    if not frames((ROOT / QUEUE).read_text(encoding="utf-8")):
        return True
    if sys.platform != "darwin" or not Path(FIGCRAFT).exists():
        print("  The design file needs FigCraft on the Mac: run this there.")
        return True
    port = "47329"  # a port of its own: a FigCraft that a person has open is left alone
    # A profile of its own: with the person's one it opens their last files, and an open file can't be saved over.
    profile = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
    keys = Path.home() / "Library/Application Support/FigCraft/control"  # build.py reads the port's token here
    keys.mkdir(parents=True, exist_ok=True)
    (Path(profile.name) / "control").symlink_to(keys)
    start = shutil.copy(ROOT / DESIGN, profile.name)
    app = subprocess.Popen([FIGCRAFT, "--control", port, "--automation-read-root", str(ROOT),
                            "--automation-write-root", str(ROOT / "design"), start],  # build.py needs a document open
                           env={**os.environ, "FIGCRAFT_CONFIG_DIR": profile.name},
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        for _ in range(30):
            time.sleep(2)
            done = subprocess.run(["uv", "run", "--no-project", "python", "design/figcraft/build.py", "all", "--save"],
                                  cwd=ROOT, env={**os.environ, "FIGCRAFT_PORT": port}, capture_output=True,
                                  encoding="utf-8")
            # Not only "refused": a frame has it in its name.
            if not any(wait in done.stderr for wait in ("ConnectionRefusedError", "no active document")):
                break
        print((done.stdout + done.stderr).strip()[-1500:])
        return done.returncode == 0
    finally:
        app.terminate()
        app.wait()
        profile.cleanup()


def fix(last):
    """Every update that a script can do. Look at `git diff` and commit."""
    good = True
    for folder in raised(last):
        raise_version(folder)
    # First of all: the roadmap's copies follow what it writes. Its readers are signed in on the Mac only.
    readers = [([sys.executable, "tool/plan_check.py"], ".")] if sys.platform == "darwin" and plan(last) else []
    for words, folder in (
        *readers,
        (["dart", "run", "tool/screen_lists.dart"], "."),
        (["dart", "run", "tool/command_docs.dart"], "packages/anthorum_core"),
        ([sys.executable, "tool/roadmap.py", "sync"], "."),
        (["uv", "run", "--no-project", "python", "design/figcraft/build.py", "audit", "--queue"], "."),
    ):
        print("+", " ".join(words), flush=True)
        done = subprocess.run(words, cwd=ROOT / folder, capture_output=True, encoding="utf-8")
        if done.returncode:
            print((done.stdout + done.stderr).strip()[-1500:])
            good = False
    return figcraft() and good


def main(argv):
    release = "--release" in argv
    # The tag of the version being released is on this commit: compare with the one before.
    last = git("describe", "--tags", "--abbrev=0", "--match", "v[0-9]*", "HEAD^").strip()
    fixed = fix(last) if "--fix" in argv else True
    faults, said = doors(git("show", f"{last}:{DOORS}"), (ROOT / DOORS).read_text(encoding="utf-8"))
    behind, bare = guides(last)
    behind += frames((ROOT / QUEUE).read_text(encoding="utf-8"))
    behind += plan(last)
    behind += [(EXTENSIONS[folder][0], f"{folder} changed since {last} and is still {version_at('HEAD', folder)}: "
                "python3 tool/release_check.py --fix") for folder in raised(last)]
    if release:
        shown, unsure = in_stores(last)
        behind += shown
        said += unsure
        live, down = outside(last, git("rev-parse", f"{last}:assets/sample_vault").strip())
        behind += live + universe() + job(JOB, time.time())
        said += down
        said += too_soon(int(git("log", "-1", "--format=%ct", last).strip()), time.time(), waiting_checks())
    behind, waits = let_wait(behind, git("log", "--format=%B", f"{last}..HEAD"))
    said += waits
    if bare:
        said.append(f"changed a lot and named no guide in {FEATURES}: {', '.join(bare)}")
    late = [f"{name}: {why}" for name, why in behind]
    if release and tuple(int(n) for n in re.findall(r"\d+", last)[:2]) >= STRICT:
        faults += late
    else:
        said += [f"to do before a release: {line}" for line in late]
    print(f"What follows the app, since {last}")
    for line in said:
        print(f"  {line}")
    for line in faults:
        print(f"  BEHIND: {line}")
    return 0 if fixed and not faults else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
