#!/usr/bin/env python3
"""List import cycles, imports against the layers and the biggest Dart libraries.

    python3 tool/cycles.py               # the report (also tool/explore.sh --cycles)
    python3 tool/cycles.py --base HEAD^1 # CI: fails on any cycle or upward import, and on a bigger biggest library

Cycles and upward imports are at 0 and stay there (CON.8). For the biggest
library the commit before is the ceiling, so it can only get smaller. Reads the files only: no Dart needed.

- A library is a file with its `part` files; tests and generated files are left out.
- A file cycle: libraries that reach each other through imports and exports.
- A folder cycle: two folders of lib/ that import each other. The files directly
  in lib/ are not one folder with one purpose: only LAYERS covers them.
- An upward import: from a lower layer of LAYERS to a higher one.
"""
import argparse
import io
import posixpath
import re
import subprocess
import sys
import tarfile
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

# Low to high. A name is a folder or file in lib/; the longest name that fits a
# file counts, so a screen can stand above the rest of its folder. A library may
# import its own layer and the ones below. packages/ cannot import the app.
LAYERS = [
    ("base", """
        anthorum_assets.dart app_version.dart article_status.dart audio_path.dart battery_mode.dart diagnostics
        board_kinds.dart entity_kinds.dart extensions.dart
        flutter_typst_inspector.dart heal_card.dart
        models.dart nfc.dart play_build.dart
        typst_body_check.dart typst_brackets.dart
        index_views.dart scanner.dart short_command_registry.dart stay_awake.dart sync_when.dart
        vault_lock.dart"""),
    ("services", """
        ai android_updater.dart article_jobs.dart audio bibliography.dart bot_vault box_facts.dart
        calendar_feeds.dart windows_time_zones.dart calendar_link.dart controlled_editor.dart database
        desktop_updater.dart diagnostics/startup_trace.dart due_phrase.dart editor_autocomplete.dart enrich_ledger_retry.dart enrich_support.dart
        favorites.dart first_page.dart free_asset.dart github group_spaces.dart import import_error.dart
        legacy_data.dart live login_start.dart markdown_article_import.dart metadata_lines.dart
        mobile_share_intake.dart module_pack_io.dart namespace_migration.dart nextcloud_sync
        nextcloud_sync.dart online_access.dart open_requests.dart p2p page_requests.dart page_versions.dart pdf platform_file_actions.dart preview_tree.dart
        processing_jobs.dart project_file_guard.dart reading_log.dart
        report.dart retrieval review_queue.dart rich_editor sample_vault.dart
        marking_storage.dart saved_searches.dart screenshot_events.dart screenshots_auto_send.dart
        screenshots_host.dart screenshots_ocr.dart
        screenshots_pull.dart search_match_label.dart server_steps.dart share_senders.dart share_spaces.dart sync_notices.dart sync_paths.dart sync_review.dart vault_id.dart
        sync_status.dart task_agenda.dart task_checkbox.dart task_source.dart
        day_events.dart incoming_day.dart entry_visibility.dart vault_bin.dart
        settled_pages.dart sync_versions.dart task_scheduler.dart thesis unsaved_text.dart unused_pictures.dart
        usage_counter.dart vault.dart vault_facts.dart vault_p2p.dart vault_trace.dart vault_registry.dart vault_watcher.dart web_article.dart
        web_clip_server.dart write_turns.dart removed_by_hand.dart thing_bin.dart thing_delete.dart things.dart book_progress.dart project_vaults.dart"""),
    ("state", "audio_note_writes.dart incoming_writes.dart screenshot_import.dart vault_service.dart vault_worker.dart workspace_controller.dart"),
    ("ui", """
        atlas_views.dart board_pdf.dart graph_export.dart image_crop.dart knowledge_screen.dart month_calendar.dart
        pdf/pdf_reader_screen.dart pdf/pdf_text_view.dart review rich_editor.dart
        rich_editor/block_palette.dart rich_editor/block_write.dart rich_editor/math_view.dart table voronoi_view.dart widgets"""),
    ("app", "app_mobile app_mobile.dart cli_setup.dart exit_limit.dart exit_request.dart main.dart"),
]
RANK = {f"lib/{name}": rank for rank, (_, names) in enumerate(LAYERS) for name in names.split()}
SERVICES = 1  # what a file without a place counts as

SOURCE = re.compile(r"(lib|packages/[^/]+/(lib|bin))/.+\.dart")
GENERATED = re.compile(r"\.(g|freezed)\.dart$|/lib/src/rust/")
DIRECTIVE = re.compile(r"""^[ \t]*(import|export|part\s+of|part)\s+(['"][^;]*);""", re.M)
CONDITION = re.compile(r"\bif\s*\([^)]*\)")
FIRST = re.compile(r"""\s*['"]([^'"]+)['"]""")


def from_disk(root=ROOT):
    names = subprocess.run(["git", "ls-files", "-z", "-co", "--exclude-standard", "--", "lib", "packages"],
                           cwd=root, check=True, capture_output=True, text=True).stdout.split("\0")
    return {n: (root / n).read_text(encoding="utf-8") for n in names if SOURCE.fullmatch(n) and (root / n).is_file()}


def from_commit(commit, root=ROOT):
    data = subprocess.run(["git", "archive", commit, "lib", "packages"], cwd=root, check=True,
                          capture_output=True).stdout
    with tarfile.open(fileobj=io.BytesIO(data)) as tar:
        return {m.name: tar.extractfile(m).read().decode("utf-8") for m in tar
                if m.isfile() and SOURCE.fullmatch(m.name)}


def resolve(file, uri):
    if uri.startswith("package:"):
        package, _, path = uri[len("package:"):].partition("/")
        return f"lib/{path}" if package == "anthorum" else f"packages/{package}/lib/{path}"
    return posixpath.normpath(posixpath.join(posixpath.dirname(file), uri))


# A comment for tool/screen_lists.dart is no code of the library it stands in.
MARK = re.compile(r"\s*// (Surface|Frame|No frame|Feature): ")


def directives(file, text):
    """(kind, target) of each directive; a conditional import has several targets."""
    for kind, rest in DIRECTIVE.findall(text):
        for piece in CONDITION.split(rest):
            uri = FIRST.match(piece)
            if uri:
                yield kind, resolve(file, uri[1])


def place(file):
    """The layer of a library in lib/, or None when LAYERS does not name it."""
    parts = file.split("/")
    return next((RANK[p] for p in ("/".join(parts[:n]) for n in range(len(parts), 1, -1)) if p in RANK), None)


def folder(file):
    parts = file.split("/")
    return "/".join(parts[:2]) if parts[0] == "lib" and len(parts) > 2 else None


class Graph:
    def __init__(self, texts):
        texts = {f: t for f, t in texts.items() if not GENERATED.search(f)}
        found = {f: list(directives(f, t)) for f, t in texts.items()}
        owner = {part: f for f, all_ in found.items() for kind, part in all_ if kind == "part" and part in texts}
        self.lines = Counter()
        for f, t in texts.items():
            self.lines[owner.get(f, f)] += sum(not MARK.match(line) for line in t.splitlines())
        self.imports = {(owner.get(f, f), owner.get(to, to)) for f, all_ in found.items()
                        for kind, to in all_ if kind in ("import", "export") and to in texts}
        self.imports = {(a, b) for a, b in self.imports if a != b}
        self.cycles = self._cycles()
        inside = {f: n for n, cycle in enumerate(self.cycles) for f in cycle}
        self.cyclic = {(a, b) for a, b in self.imports if a in inside and inside[a] == inside.get(b)}
        between = Counter((folder(a), folder(b)) for a, b in self.imports)
        self.pairs = {(a, b): (n, between[b, a]) for (a, b), n in between.items()
                      if a and b and a < b and between[b, a]}
        self.upward = {(a, b) for a, b in self.imports if a.startswith("lib/") and b.startswith("lib/")
                       and self.rank(a) < self.rank(b)}
        self.unplaced = {f for f in self.lines if f.startswith("lib/") and place(f) is None}

    @staticmethod
    def rank(file):
        found = place(file)
        return SERVICES if found is None else found

    def _cycles(self):
        targets = defaultdict(set)
        for a, b in self.imports:
            targets[a].add(b)

        def reach(start):
            seen, todo = set(), [start]
            while todo:
                for f in targets[todo.pop()] - seen:
                    seen.add(f)
                    todo.append(f)
            return seen

        reached = {f: reach(f) for f in list(targets)}
        cycles = {frozenset(g for g in to if f in reached.get(g, ())) for f, to in reached.items() if f in to}
        return sorted((sorted(c) for c in cycles), key=lambda c: (-len(c), c))

    def biggest(self, count=1):
        return sorted(self.lines.items(), key=lambda x: (-x[1], x[0]))[:count]


def arrow(edge):
    return f"{edge[0]} -> {edge[1]}"


def problems(now, before):
    """What must not be there, and what is worse than before; empty when nothing is."""
    out = []

    def check(what, found, how):
        if found:
            out.append("\n".join([f"{what}: {len(found)}, must be 0. {how}"] + [f"  {line}" for line in sorted(found)]))

    check("Imports inside file cycles", {arrow(e) for e in now.cyclic},
          "Move what both files need into a third file.")
    check("Folder cycles", {" <-> ".join(p) for p in now.pairs},
          "Two folders import each other; let one of them know nothing of the other.")
    check("Upward imports", {arrow(e) for e in now.upward},
          "A lower layer (LAYERS in tool/cycles.py) must not import a higher one: pass the value in, "
          "or move the shared code down.")
    if now.lines and before.lines:
        (name, size), (old_name, old_size) = now.biggest()[0], before.biggest()[0]
        if size > old_size:
            out.append(f"Biggest library: {old_size:,} lines before ({old_name}), {size:,} now ({name}). "
                       "Put new code into a library of its own.")
    for f in sorted(now.unplaced - before.unplaced):
        out.append(f"{f} has no layer: add it to LAYERS in tool/cycles.py.")
    return out


def report(g):
    names = [name for name, _ in LAYERS]
    out = [f"{len(g.cycles)} file cycles, {len(g.cyclic)} imports inside them"]
    for cycle in g.cycles:
        out.append(f"  {len(cycle)} libraries, {sum(g.lines[f] for f in cycle):,} lines: {', '.join(cycle)}")
    out.append(f"{len(g.pairs)} folder cycles (imports each way)")
    out += [f"  {a} <-> {b}: {n} / {m}" for (a, b), (n, m) in sorted(g.pairs.items())]
    out.append(f"{len(g.upward)} upward imports (layers, low to high: {', '.join(names)})")
    out += [f"  {names[g.rank(e[0])]} to {names[g.rank(e[1])]}: {arrow(e)}" for e in sorted(g.upward)]
    out.append("Biggest libraries, in lines with their parts")
    out += [f"  {size:,} {name}" for name, size in g.biggest(10)]
    if g.unplaced:
        out.append("Without a layer: " + ", ".join(sorted(g.unplaced)))
    return "\n".join(out)


def by_file(g):
    """One line per file with something to say, for the slices of `tool/explore.sh --audit`."""
    said = defaultdict(list)
    for cycle in g.cycles:
        for f in cycle:
            said[f].append(f"cycle of {len(cycle)}")
    for a, b in sorted(g.upward):
        said[a].append(f"upward to {b}")
    return "\n".join(f"{f}\t{', '.join(what)}" for f, what in sorted(said.items()))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--base", metavar="COMMIT", help="fail on a cycle, an upward import, or a biggest library bigger than at COMMIT")
    parser.add_argument("--files", action="store_true", help="one line per file: its cycle and its upward imports")
    args = parser.parse_args()
    now = Graph(from_disk())
    if args.files:
        print(by_file(now))
        return 0
    if not args.base:
        print(report(now))
        return 0
    found = problems(now, Graph(from_commit(args.base)))
    print("\n".join(found) or f"No cycles, no upward imports, biggest library {now.biggest()[0][1]:,} lines, "
          f"no bigger than at {args.base}.")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
