#!/usr/bin/env python3
"""Check that a pull request that changes the app says so.

    python3 tool/pr_notes.py --base origin/main

An app change needs a new line in CHANGELOG.md, and a change to a file a guide
describes needs that guide. A line in the pull request's description or in one
of its commit messages is the way out, with a reason:

    No user change: <reason>
    Guide unchanged: <reason>

Changed app code needs a changed test, so that a repair can't come undone:

    No test: <reason>

A new code file needs its place in design/features.json: there is no way out,
it is one comment, `Feature: <id>`, and `dart run tool/screen_lists.dart`. Nor is
there one for a screen or dialog without a frame: their number may only fall.

A change to the files that an open task of the plan lists says what became of
the task: tick it or end its line in docs/plans/activity-plan.md with what is
left, or write, with the ids:

    Not this task: WB.16 (<reason>)

Only committed changes count.
"""
import argparse
import json
import os
import re
import subprocess
import sys
import urllib.request
from fnmatch import fnmatchcase

import roadmap
from cycles import GENERATED

APP = (
    "lib/*",
    "typst/*",
    "packages/*/lib/*",
    "packages/*/bin/*",
    "packages/*/src/*",
    "packages/*/rust/src/*",
    "android/*",
    "ios/*",
    "macos/*",
    "linux/*",
    "windows/*",
    "assets/*",
)
TEST_FOLDERS = {"test", "tests", "androidTest", "RunnerTests"}

CORE = "packages/anthorum_core/lib/src/"
# Guide -> the files it describes. Only clear cases, taken from what it says.
GUIDES = {
    "docs/mcp.md": ("packages/anthorum_core/bin/mcp.dart",),
    "docs/sharing.md": (
        CORE + "share.dart",
        CORE + "review_package.dart",
        CORE + "group_space.dart",
        CORE + "age.dart",
        "lib/share_spaces.dart",
        "lib/group_spaces.dart",
        "lib/widgets/share_sheets.dart",
        "lib/p2p/live_share.dart",
    ),
    # Folders, the bundled command line, file previews, passwords and backup.
    "docs/app-folders.md": (
        CORE + "app_paths.dart",
        CORE + "cli_install.dart",
        CORE + "folder_lock.dart",
        "packages/anthorum_ui/lib/anthorum_home.dart",
        "lib/cli_setup.dart",
        "packages/anthorum_ui/lib/folder_secrets.dart",
        "packages/anthorum_engine/src/thumbnail.rs",
    ),
    "docs/learning-and-repair.md": (
        CORE + "enrich_feedback.dart",
        CORE + "proposal_origin.dart",
        CORE + "learn_report.dart",
        CORE + "heal_*.dart",
        CORE + "corrections.dart",
        CORE + "held_facts.dart",
        CORE + "passages.dart",
        CORE + "standing_claims.dart",
        CORE + "enrich.dart",
        CORE + "agent_edits.dart",
        "lib/workspace_heal.dart",
        CORE + "lessons.dart",
        "lib/widgets/incoming/learned_list.dart",
        "lib/widgets/settings/repairs_page.dart",
    ),
    "docs/editors.md": (CORE + "language_server.dart", CORE + "preview_server.dart"),
    "docs/vault-format.md": (
        CORE + "page_format.dart",
        CORE + "annotations.dart",
        CORE + "document_templates.dart",
        CORE + "document_status.dart",
        "typst/vault/tylog.typ",
    ),
    "docs/graph-format.md": (CORE + "graph_*.dart",),
    "docs/extension-packs.md": (
        CORE + "module_pack.dart",
        CORE + "mounts.dart",
        CORE + "extension_registry.dart",
        "lib/module_pack_io.dart",
    ),
    "docs/audio-transcription.md": (
        "lib/audio/transcript_jobs.dart",
        "lib/audio/processing_policy.dart",
    ),
    "docs/modules/workers/feeds.md": ("tool/feeds_worker.py",),
    "docs/modules/workers/readings.md": ("tool/readings_worker.py", "arduino/AnthorumLog/src/*"),
    "docs/modules/workers/contact-book.md": ("tool/contact_book.py",),
    "docs/sync-troubleshooting-android.md": (
        "lib/nextcloud_sync.dart",
        "lib/nextcloud_sync/path_sync.dart",
        "lib/nextcloud_sync/conflict*.dart",
        "lib/workspace_sync.dart",
    ),
}


def is_app(path):
    if path.endswith(".md") or TEST_FOLDERS.intersection(path.split("/")[:-1]):
        return False
    return any(fnmatchcase(path, glob) for glob in APP)


def is_test(path):
    name = path.split("/")[-1]
    return bool({*TEST_FOLDERS, "integration_test"}.intersection(path.split("/")[:-1])
                or name.startswith(("test_", "tests.")) or re.search(r"_test\.\w+$", name))


def needs_test(path):
    """App code in Dart or Rust; what a tool writes is not code of ours."""
    return is_app(path) and path.endswith((".dart", ".rs")) and not is_test(path) and not GENERATED.search(path)


def said(label, texts):
    """True when a text has a line `label: reason`; a placeholder is no reason."""
    for text in texts:
        visible = re.sub(r"<!--.*?-->", "", text, flags=re.S)
        for line in visible.splitlines():
            match = re.match(rf"\s*{re.escape(label)}:(.*)", line, re.I)
            reason = match.group(1).strip() if match else ""
            if reason and not re.fullmatch(r"<[^>]*>", reason):
                return True
    return False


INVENTORY = "design/screen_inventory.json"
CODE = re.compile(r"\.(dart|py|sh|ps1|kt|java|swift|rs|c|cc|cpp|h|m|mm|js|mjs|ts)$")


def without_feature(new, features):
    """The code files in `new` that no entry of the feature list covers."""
    entries = [entry for f in features.values() for entry in f["files"]]
    return [p for p in new if CODE.search(p) and not p.startswith(("docs/", "design/"))
            and not TEST_FOLDERS.intersection(p.split("/")[:-1]) and not p.split("/")[-1].startswith("test_")
            and not re.search(r"_test\.\w+$|\.(g|freezed)\.dart$|frb_generated|GeneratedPluginRegistrant", p)
            and not any(p == e or e.endswith("/") and p.startswith(e) for e in entries)]


def unframed(inventory):
    """How many screens and dialogs of design/screen_inventory.json have no frame."""
    return len(inventory["unframed"]) + len(inventory["dialogs"]["unframed"])


def unanswered(tasks, texts):
    """The tasks that no line `Not this task: ID (reason)` names."""
    lines = [line for text in texts for line in re.sub(r"<!--.*?-->", "", text, flags=re.S).splitlines()
             if re.match(r"\s*Not this task:", line, re.I)]
    named = {tid for line in lines for tid in roadmap.ID_IN_TEXT.findall(line)}
    return [tid for tid in tasks if tid not in named]


def problems(changed, changelog_added, texts, homeless=(), frameless=(0, 0), tasks=()):
    """What is missing, as messages; empty when the pull request is fine."""
    found = []
    app = [path for path in changed if is_app(path)]
    if app and not changelog_added and not said("No user change", texts):
        more = f" and {len(app) - 3} more" if len(app) > 3 else ""
        found.append(
            f"The app changed ({', '.join(app[:3])}{more}) but CHANGELOG.md has no new line.\n"
            "  Either add a line under Unreleased in CHANGELOG.md,\n"
            "  or write `No user change: <reason>` in the pull request's description or a commit message."
        )
    code = [path for path in changed if needs_test(path)]
    if code and not any(map(is_test, changed)) and not said("No test", texts):
        more = f" and {len(code) - 3} more" if len(code) > 3 else ""
        found.append(
            f"Code changed ({', '.join(code[:3])}{more}) but no test did.\n"
            "  Either add a test that fails without the change (docs/dev/testing.md),\n"
            "  or write `No test: <reason>` in the pull request's description or a commit message."
        )
    stale = []
    for guide, globs in GUIDES.items():
        files = [p for p in changed if any(fnmatchcase(p, g) for g in globs)]
        if files and guide not in changed:
            stale.append(f"  {', '.join(files)} changed, {guide} did not.")
    if stale and not said("Guide unchanged", texts):
        found.append(
            "A guide may be out of date:\n" + "\n".join(stale) + "\n"
            "  Either update the guide,\n"
            "  or write `Guide unchanged: <reason>` in the pull request's description or a commit message."
        )
    if homeless:
        found.append("New code files without a feature:\n" + "".join(f"  {p}\n" for p in homeless)
                     + '  Write `Feature: <id>` (an id of design/features.json) in a comment at the top of each,\n'
                     '  then run `dart run tool/screen_lists.dart`.')
    if asked := unanswered(tasks, texts):
        found.append(
            f"This change touches the files of open tasks in the plan: {', '.join(asked)}.\n"
            "  Read each with `python3 tool/roadmap.py show ID`. Built by this change: tick it in\n"
            "  docs/plans/activity-plan.md, or end its line with `(DATE: built in PR N; left: ...)` or\n"
            "  `(DATE: partly built in PR N; left: ...)`, then `python3 tool/roadmap.py sync`.\n"
            f"  Not built: write `Not this task: {', '.join(asked)} (<reason>)` in the pull request's description\n"
            "  or a commit message."
        )
    before, now = frameless
    if now > before:
        found.append(f"design/screen_inventory.json: {now} screens and dialogs without a frame, {before} before.\n"
                     "  A new one needs its frame (docs/design-system.md, Design pipeline).")
    return found


def git(*args):
    return subprocess.run(
        ["git", *args], check=True, capture_output=True, encoding="utf-8", errors="replace"
    ).stdout


def read_git(base):
    """Changed files, whether CHANGELOG.md got a line, and the commit messages."""
    span = f"{base}...HEAD"
    changed = [p for p in git("diff", "--name-only", "--no-renames", "-z", span).split("\0") if p]
    diff = git("diff", "--unified=0", "--no-ext-diff", span, "--", ":(top)CHANGELOG.md")
    hunks = diff.partition("\n@@")[2]
    added = any(line.startswith("+") and line[1:].strip() for line in hunks.splitlines())
    messages = [m for m in git("log", "-z", "--format=%B", f"{base}..HEAD").split("\0") if m]
    return changed, added, messages


def description(env):
    """The pull request's description: live from GitHub, else as in the event."""
    if env.get("GITHUB_EVENT_NAME") != "pull_request":
        return ""
    try:
        with open(env["GITHUB_EVENT_PATH"], encoding="utf-8") as file:
            event = json.load(file)["pull_request"]
    except (OSError, KeyError, ValueError) as error:
        print(f"Could not read the event ({type(error).__name__}).", file=sys.stderr)
        return ""
    try:
        request = urllib.request.Request(
            f"https://api.github.com/repos/{env['GITHUB_REPOSITORY']}/pulls/{int(event['number'])}",
            headers={
                "Accept": "application/vnd.github+json",
                "Authorization": f"Bearer {env['GITHUB_TOKEN']}",
                "User-Agent": "pr-notes",
            },
        )
        with urllib.request.urlopen(request, timeout=20) as response:
            return json.load(response)["body"] or ""
    except Exception as error:  # any failure: the event's copy will do
        print(f"Could not read the live description ({type(error).__name__}).", file=sys.stderr)
        return event.get("body") or ""


# A cloud session keeps no log that a script can measure, so the session looks itself.
CLOUD_REMINDER = ("Before the next task: `get_session` without an id shows context_usage. Over 150,000 used tokens: "
                  "write the state down and ask for a new thread (docs/dev/workers.md).")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--base", required=True, help="the branch or commit the change goes into")
    changed, added, messages = read_git(parser.parse_args(argv).base)
    base = parser.parse_args(argv).base
    new = [p for p in git("diff", "--name-only", "--no-renames", "--diff-filter=A", "-z", f"{base}...HEAD").split("\0") if p]
    top = git("rev-parse", "--show-toplevel").strip()
    try:
        with open(os.path.join(top, "design/features.json"), encoding="utf-8") as file:
            homeless = without_feature(new, json.load(file)["features"])
    except FileNotFoundError:
        homeless = []
    frameless = (0, 0)
    if INVENTORY in changed:
        try:
            frameless = tuple(unframed(json.loads(git("show", f"{at}:{INVENTORY}")))
                              for at in (git("merge-base", base, "HEAD").strip(), "HEAD"))
        except subprocess.CalledProcessError:
            pass  # the list is new or gone
    plan = roadmap.TRACKER.relative_to(roadmap.ROOT).as_posix()
    try:
        tasks = roadmap.beside(git("show", f"{git('merge-base', base, 'HEAD').strip()}:{plan}"),
                               git("show", f"HEAD:{plan}"), changed)
    except subprocess.CalledProcessError:
        tasks = []  # no plan on one side
    found = problems(changed, added, [description(os.environ), *messages], homeless, frameless, tasks)
    for message in found:
        print(message)
    if not found:
        print("Notes are in order.")
        if os.environ.get("CLAUDE_CODE_REMOTE") and not os.environ.get("CI"):
            print(CLOUD_REMINDER)
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
