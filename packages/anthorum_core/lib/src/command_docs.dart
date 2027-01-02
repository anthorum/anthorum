/// The one table of `anthorum` commands. `anthorum --help`,
/// `docs/commands.md` and the tool table in `docs/mcp.md` are made from here
/// and from `mcpTools`: run `dart run tool/command_docs.dart` after a change.
library;

/// One command: [usage] lines as typed, then what it does.
class CliCommand {
  const CliCommand(this.name, this.usage, this.help);
  final String name;
  final List<String> usage;

  /// Plain sentences. Keep `<placeholders>` and paths inside backticks, or
  /// the website drops or reshapes them.
  final List<String> help;
}

const cliCommandGroups = <String, List<CliCommand>>{
  'Vault': [
    CliCommand(
      'init',
      ['anthorum init [vault=.]'],
      ['Creates a vault in the folder, or brings its managed files up to date.'],
    ),
    CliCommand(
      'index',
      ['anthorum index [vault=.] [--force]'],
      [
        'Scans the notes, writes the index and search data, and publishes '
            'them for your other devices; `--force` reads every note again.',
      ],
    ),
    CliCommand(
      'cluster',
      ['anthorum cluster <vault>'],
      [
        'Groups related notes and writes proposals; it does work only once a '
            'day after 03:00 or when a run was requested, so it can be '
            'scheduled often.',
      ],
    ),
    CliCommand(
      'cluster-diff',
      ['anthorum cluster-diff --vault <dir> --from YYYY-MM-DD --to YYYY-MM-DD'],
      ['Says how the groups of notes changed between two saved days.'],
    ),
    CliCommand(
      'rename-helper',
      ['anthorum rename-helper <vault> [--to tylog|anthorum] [--backup <dir>]'],
      [
        'Counts the notes that call the Typst helper by its old name '
            '`tylog`, or with `--backup` renames it to `anthorum` in all of '
            'them, after copying each original to the backup folder.',
        '`--to tylog` renames it back.',
        'Quit the app first. Every device needs 0.49.1 or later: older ones '
            'cannot read the renamed notes. The vault\'s '
            '[format number](vault-format.md#format-number) becomes 2.',
      ],
    ),
    CliCommand(
      'project-move',
      [
        'anthorum project-move <vault> <project> <own-vault> [--also PATH]… '
            '[--without PATH]… [--copy | --back] [--write]',
      ],
      [
        'Moves a project or trip (its id, path or title) with its pages, '
            'boards and files into a new vault, or with `--copy` leaves the '
            'original too. Without `--write` it only lists what goes, what '
            'stays and why.',
        '`--also` and `--without` add or leave out one page or board. '
            '`--back` puts everything back, with what was changed since; the '
            'other vault stays for you to delete.',
        'Quit the app first. How it works: '
            '[A project in its own vault](project-vaults.md).',
      ],
    ),
    CliCommand(
      'clean-legacy',
      ['anthorum clean-legacy [--apply]'],
      [
        'Lists the old TyLog files outside the vault, or with `--apply` moves '
            'them into the app folders; notes are never touched.',
      ],
    ),
    CliCommand(
      'import-contacts',
      [
        'anthorum import-contacts --vault <dir> --file <contacts.vcf|contacts.csv> [--write]',
      ],
      [
        'Makes person notes from a contacts file without changing existing '
            'files; without `--write` it only counts them.',
      ],
    ),
  ],
  'Notes': [
    CliCommand(
      'add-note',
      ['anthorum add-note <vault> <file.typ|file.md> [--id ID] [--title T]'],
      [
        'Makes a page from a Typst or Markdown file and prints its path and '
            'id; the file stays as it is.',
        'A Typst file with a note header keeps it. Pictures beside the file '
            'are not copied.',
        'To link the page from a day: `anthorum call <vault> daily_append '
            '\'{"date": "2026-11-05", "text": "Read", "link": "ID"}\'`.',
      ],
    ),
    CliCommand(
      'rename-page',
      ['anthorum rename-page <vault> <page> <new title> [--later]'],
      [
        'Asks the app that has the vault open to give a page a new title; '
            'the page keeps its id and its links follow. `<page>` is an id, a '
            'vault path or a title.',
        'Without an open app nothing changes; with `--later` the app does it '
            'when it next opens the vault. When it can\'t, the next '
            '`rename-page` or `join-pages` on that vault says why. Exit code '
            '75: the app is still working on it.',
      ],
    ),
    CliCommand(
      'join-pages',
      ['anthorum join-pages <vault> <page to keep> <page to remove> [--later]'],
      [
        'Asks the open app to join two pages: the text of the second moves to '
            'the first, and its links then open the first. Both pages are '
            "copied to the app's backup folder before.",
        '`--later` as for `rename-page`.',
      ],
    ),
    CliCommand(
      'show',
      [
        'anthorum show <file.typ | note id | title> [--vault DIR] [--width N] [--plain | --color]',
      ],
      ['Prints a note in the terminal (pipe to `less -R` for paging).'],
    ),
    CliCommand(
      'export',
      ['anthorum export <file.typ> [output.pdf]'],
      ['Compiles a note to PDF with the installed `typst` program.'],
    ),
    CliCommand(
      'tasks',
      [
        'anthorum tasks <vault> [words] [--status S] [--parent ID] [--where field:op:value]… [--board B] [--view NAME] [--sort due,-priority] [--columns a,b] [--limit N] [--cursor C] [--json]',
      ],
      [
        "Lists tasks with the filters of the app's boards, 25 at a time.",
        'Fields for `--where`: `status`, `parent`, `priority`, `scheduled`, '
            '`due`, `tags`, `assignees`, `text` or an own field.',
        'Ops: `equals`, `anyOf` (`tags:anyOf:a,b`), `contains`, `isEmpty`, '
            '`isNotEmpty`, `before`, `after`, `on`, `withinDays`, `gt`, '
            '`gte`, `lt`, `lte`, `isTrue`, `isFalse`.',
      ],
    ),
    CliCommand(
      'task',
      [
        'anthorum task <vault> <task id> [--status S] [--clock] [--left TEXT] [--scheduled DAY] [--due DAY] [--priority P] [--parent ID] [--person ID]… [--field name=value]… [--note ID]',
      ],
      [
        'Changes one task; `none` clears a day, the parent, the people or what is left.',
        '`--left` says what remains of a task that is built already, for '
            'example a try on a phone. A task that is done has nothing left.',
        'Your running clock stays as it is; `--clock` with status `doing` '
            'starts the clock of this task and stops the one that runs.',
      ],
    ),
    CliCommand(
      'loans',
      [
        'anthorum loans <vault> [--from YYYY-MM-DD] [--to YYYY-MM-DD] [--csv out] [--jsonl out]',
      ],
      [
        'Prints how often and how long each piece of equipment was lent.',
        '`--jsonl` exports every loan task; `--from`/`--to` affect totals only.',
      ],
    ),
  ],
  'Sharing': [
    CliCommand(
      'share-build',
      [
        'anthorum share-build <vault> <share-id> <out.anthorumshare> [--owner NAME] [--recipient age1…]… [--passphrase P|-] [--dry-run]',
      ],
      [
        'Builds a share file from a share record of the vault; `--dry-run` '
            'lists what would go in. `--passphrase -` reads it from standard '
            'input. A share without a password refuses both ways to lock.',
      ],
    ),
    CliCommand(
      'share-open',
      [
        'anthorum share-open <file.anthorumshare> <space-dir> [--identity FILE] [--passphrase P|-]',
      ],
      [
        'Opens a share file into a shared-space folder; files you changed '
            'there are kept.',
      ],
    ),
    CliCommand(
      'review-build',
      [
        'anthorum review-build <space-dir> <out.anthorumreview> <reviewer name> <reviewer-id>',
      ],
      ['Packs your review notes from a shared space to send to the owner.'],
    ),
    CliCommand(
      'review-open',
      ['anthorum review-open <file.anthorumreview> <vault>'],
      ["Adds a reviewer's notes to the owner's vault under `notes/reviews/`."],
    ),
    CliCommand(
      'group-sync-build',
      ['anthorum group-sync-build <space-dir> <member-id> <out.anthorumsync>'],
      ["Packs a member's edits in a group space."],
    ),
    CliCommand(
      'group-sync-open',
      ['anthorum group-sync-open <file.anthorumsync> <space-dir>'],
      [
        'Applies those edits to a group space; where both sides edited, both '
            'copies are kept.',
      ],
    ),
  ],
  'Graph and memory': [
    CliCommand(
      'graph',
      [
        'anthorum graph check <vault> [--json]',
        'anthorum graph claims <vault> [--about <id>] [--relation <r>] [--limit <n>] [--json]',
        'anthorum graph export <vault> [--format mermaid|graphml] [--about <id>] [--depth 1|2] [--unsure] [--out <file>]',
      ],
      [
        '`check` checks the claim files in `_system/derived/graph@1` and '
            '`_system/graph/model`; exit 1 on errors.',
        "`claims` lists the notes' own claims (from the saved index) and the "
            'claim files; reads only.',
        '`export` writes the same claims as a Mermaid or GraphML graph.',
      ],
    ),
    CliCommand(
      'explore',
      [
        'anthorum explore <vault> <what> [--depth 1|2] [--relation <r>] [--budget <tokens>] [--checkout <dir>]',
        'anthorum explore <vault> <what> --to <other> | --near [--budget <tokens>]',
      ],
      [
        'Shows a note, repository, file or declaration with its claims '
            'grouped by relation; reads only.',
        '`--to` shows how two of them connect, step by step; a busy tag or page '
            'counts as a detour.',
        '`--near` lists what shares the most with it and is not linked to it, '
            'pages with their open tasks and last change.',
        '`--checkout` names a folder with the code of a mapped repository; the '
            'working directory counts by itself.',
      ],
    ),
    CliCommand(
      'facts',
      [
        'anthorum facts <vault> [--status proposed|edited|accepted|retracted|superseded|all]',
        'anthorum facts <vault> add "<statement>" [--reason R] [--cite owner/name:path[#decl] | --cite note:ID]... [--source S] [--from YYYY-MM-DD] [--until YYYY-MM-DD]',
        'anthorum facts <vault> propose "<statement>" --cite C... --source S [--reason R] [--said WORDS] [--agent A] [--from D] [--until D]',
        'anthorum facts <vault> accept|retract|supersede <fact-id> [--by <new-fact-id>]',
        'anthorum facts <vault> export <folder> --repo owner/name',
        'anthorum facts <vault> import <folder>',
      ],
      [
        'Without an action it lists decisions, by default the proposed ones.',
        '`add` saves your own decision, accepted at once.',
        '`propose` makes a proposal for the user to decide (as MCP remember); '
            'refused without a source, with an unknown citation, a duplicate, '
            'or 20 waiting. `--said` keeps the exact words of the person, '
            'shown on the card in Incoming.',
        '`accept`, `retract` and `supersede` decide on one fact.',
        '`--status held` lists the ones held back because their paragraph '
            'changed or is gone; `accept` then says that the decision still '
            'holds and ties it to the paragraph as it is now.',
        '`export` copies the accepted decisions about a repository, never '
            'private ones.',
        '`import` brings the proposals waiting in that folder into Incoming.',
      ],
    ),
    CliCommand(
      'proposals',
      [
        'anthorum proposals <vault>',
        'anthorum proposals <vault> accept|reject <id>',
        'anthorum proposals <vault> mode propose|direct [--allow save_conversation,owner:NAME | --allow none]',
      ],
      [
        'Lists the changes to notes that agents suggest and that wait for you, '
            'also shown in Incoming.',
        '`accept` writes one into its note; `reject` leaves the note as it is.',
        '`mode propose` makes the write tools of agents suggest only. '
            '`--allow` names who may still write: the work log '
            '(`save_conversation`, allowed at first) or the owner of records, '
            'such as a bot.',
      ],
    ),
    CliCommand(
      'corrections',
      ['anthorum corrections check|clean <vault> [--json]'],
      [
        'Lists what still rests on text you corrected or deleted: decisions '
            'held back, and files that still name a deleted note or hold a '
            'paragraph of it. Exit code 1 when such a file is in use.',
        'Earlier versions and logs are counted on their own line: they are '
            'kept so that a deletion can be undone, and no agent tool reads '
            'them.',
        '`clean` first removes the suggestions made from deleted notes.',
      ],
    ),
    CliCommand(
      'recall',
      [
        'anthorum recall <vault> [query] [--repo owner/name] [--budget CHARS] [--as-of YYYY-MM-DD]',
      ],
      [
        'Prints the accepted decisions and notes that match the words, the '
            'same answer as MCP recall.',
      ],
    ),
    CliCommand(
      'repo-map',
      [
        'anthorum repo-map <dir> [--repo owner/name] [--commit SHA] [--out map.json] [--area A] [--budget CHARS]',
      ],
      [
        'Maps the source files of a folder and prints an overview; `--out` '
            'saves the map.',
      ],
    ),
    CliCommand(
      'dead-code',
      [
        'anthorum dead-code <dir> [--under PATH]... [--entry PATH]... [--json] [--limit N]',
      ],
      [
        'Lists declarations and files of a checkout that nothing uses, or only '
            'tests use; reads only.',
        'A script counts as unused when no settings file, workflow, Makefile '
            'or running code names it. Data tables and test fixtures are '
            'counted apart.',
        'Matching is by name: an entry marked unsure has a reason it may '
            'still be needed.',
      ],
    ),
    CliCommand(
      'audit',
      [
        'anthorum audit <dir> <state-dir> start <name> [--lines N]',
        'anthorum audit <dir> <state-dir> slice <name> <N> [--cycles FILE]',
        'anthorum audit <dir> <state-dir> read <name> <N> <path>...|--all',
        'anthorum audit <dir> <state-dir> status <name> [--all]',
        'anthorum audit <dir> <state-dir> features [<name>]',
        'anthorum audit <dir> <state-dir> paths [<path>...]',
        'anthorum audit <dir> <state-dir> findings <ledger.tsv> [<results-dir>] [--all]',
      ],
      [
        'Keeps the coverage list of a total audit: every tracked file of a '
            'checkout once, cut into slices. Writes only in the state folder.',
        '`slice` prints what the repo map knows of each file: who uses it, '
            'which tests reach it, dead code, the last change. `read` marks '
            'files as read. `status` counts them and names what is unread, '
            'or changed after it was read.',
        '`features` lists the features of design/features.json, or all that '
            'belongs to one: files, screens, settings, guides and tests.',
      ],
    ),
    CliCommand(
      'disk-space',
      ['anthorum disk-space <dir> [--limit N] [--json]'],
      [
        'Shows what fills a folder, and which parts are trash, caches or '
            'build files. It deletes nothing. `--json` prints the whole tree.',
      ],
    ),
    CliCommand(
      'recap',
      ['anthorum recap <vault> [--year YYYY]'],
      [
        'Prints your year in numbers as JSON: words, days, longest streak, '
            'tasks done and so on. It is counted on this computer from the '
            'saved index and the pages; nothing is written or sent.',
      ],
    ),
    CliCommand(
      'session-log',
      [
        'anthorum session-log <vault> --repo <dir> --transcript <file.jsonl> [--project ID | --project-title T] [--agent A] [--date YYYY-MM-DD]',
      ],
      [
        "Logs a coding session's commits and pull requests to the vault when "
            'the agent did not log the session itself.',
      ],
    ),
    CliCommand(
      'export-domain',
      [
        'anthorum export-domain --vault <dir> --id <domain|core> --out <dir> [--class <kind>]',
      ],
      [
        'Writes one field of the ontology as files: its items, your decisions '
            'about them and a Turtle file.',
      ],
    ),
  ],
  'Packs': [
    CliCommand(
      'pack-build',
      [
        'anthorum pack-build --vault <dir> --spec <file.json> --out <file.anthorumpack> [--dry-run]',
      ],
      [
        'Builds a pack from the notes that the spec file selects; `--dry-run` '
            'lists them instead of writing.',
      ],
    ),
    CliCommand(
      'pack-validate',
      ['anthorum pack-validate <file.anthorumpack>'],
      ["Checks a pack's manifest, hashes, paths and imports."],
    ),
    CliCommand(
      'pack-vault',
      [
        'anthorum pack-vault <folder> <id> <name> <version> <out.anthorumpack> [--requires-app ">=x.y.z"] [--description text]',
      ],
      [
        'Builds a vault pack, a pack that is a whole vault, from a folder; '
            'dotfiles are left out.',
      ],
    ),
    CliCommand(
      'ai-pack',
      [
        'anthorum ai-pack <vault> <id> <name> <out.anthorumpack> [--connections a,b] [--tasks screenshots,transcribe] [--version V]',
      ],
      [
        'Shares AI settings (server addresses and task routing, never keys) as '
            'a pack.',
      ],
    ),
  ],
  'Checks': [
    CliCommand(
      'learn-report',
      ['anthorum learn-report <vault> [--json] [--weeks N]'],
      [
        'Reads weekly learning and repair counts, answers per repair check and '
            'dismissals in Incoming per source.',
      ],
    ),
    CliCommand(
      'doctor',
      ['anthorum doctor [vault=.]'],
      ['Reads every note again and lists problems; exit 1 on errors.'],
    ),
    CliCommand(
      'vault-health',
      ['anthorum vault-health <vault>'],
      [
        'One look of the repair engine (`heal`): lists the automatic repairs '
            'that wait and the cards. Pages stay as they are; what only a '
            'person can mend becomes a card in Incoming.',
      ],
    ),
    CliCommand(
      'heal',
      [
        'anthorum heal <vault> [--only D] [--json OUT | --apply] | --claim | --undo ID',
      ],
      [
        'Finds problems it can fix, such as broken links and Markdown on daily '
            'pages, and only counts them unless `--apply` is given.',
        '`--claim` makes this computer the one that heals, like Repair pages '
            'automatically in Incoming; `--undo` takes one fix back.',
      ],
    ),
    CliCommand(
      'dedupe',
      ['anthorum dedupe <vault> [--apply]'],
      [
        'Finds notes that share an ID and, with `--apply`, merges, removes or '
            'renumbers the copies. Quit the app first; each changed page is '
            "copied to the app's backup folder. Copies it cannot merge are "
            'listed and keep their ID.',
      ],
    ),
    CliCommand(
      'migrate-mentions',
      ['anthorum migrate-mentions <vault> [--apply]'],
      [
        'Moves links and tags out of the old generated Mentions block into the '
            'text and header; a dry run without `--apply`, which needs the '
            "app closed and copies each page to the app's backup folder.",
      ],
    ),
    CliCommand(
      'repair-merges',
      ['anthorum repair-merges <vault> [--apply] [--only PATH]'],
      [
        'Repairs pages damaged by an old bulk merge, with a backup; a dry run '
            'without `--apply`.',
      ],
    ),
    CliCommand(
      'eval-links',
      [
        'anthorum eval-links --vault <dir> --gold <file.jsonl> [--ontology] [--per-source] [--ledger-before YYYY-MM-DD]',
        'anthorum eval-links --vault <dir> --sample N --out <file.jsonl> [--ambiguous]',
        'anthorum eval-links --vault <dir> --gold <file.jsonl> --ask --out <file.jsonl> [--ledger-before YYYY-MM-DD]',
      ],
      [
        'Measures link suggestions against a file of right answers, or with '
            '`--sample` writes mentions to label. `--ask` keeps only the '
            'mentions whose answer can show whether learning helps.',
      ],
    ),
    CliCommand(
      'slm-readiness',
      ['anthorum slm-readiness --vault <dir>'],
      [
        'Shows for each class how much decision data there is for training a '
            'small model, and what is missing.',
      ],
    ),
  ],
  'Editors': [
    CliCommand(
      'mcp',
      [
        'anthorum mcp <vault>',
        'anthorum mcp <vault> --new-key',
        'anthorum mcp <vault> --http --public-url <https address> [--port N]',
        'anthorum mcp <vault> --http --funnel [--port N]',
      ],
      [
        'Runs the MCP server for agents on standard input and output.',
        '`--http`: the same for chats on the web, by the rules of the '
            '[online door](mcp.md#online-door). It listens on this computer only.',
        '`--funnel`: also opens the tunnel to the door, with Tailscale Funnel, '
            'until standard input closes. It prints one JSON object a line.',
        '`--new-key`: makes the key of that door, shows it once and ends every '
            'sign-in.',
      ],
    ),
    CliCommand(
      'call',
      ["anthorum call <vault> <tool> ['{json arguments}']"],
      [
        'Runs one MCP tool once (for scripts and the Anthorum agent skill); '
            'without a tool, lists them.',
      ],
    ),
    CliCommand(
      'lsp',
      ['anthorum lsp [--stdio] [--syntax-only] [--offline]'],
      [
        'Language server for editors: note links, backlinks, hover, dead '
            'links.',
        '`--syntax-only` never compiles, to save memory.',
        "`--offline`: Typst packages only from the vault's `_system/packages` "
            'and local package folders, never downloaded.',
      ],
    ),
    CliCommand(
      'preview',
      ['anthorum preview <file.typ> [--port N] [--no-open] [--offline]'],
      [
        'Live preview in the browser; a click prints the source position.',
        "`--offline`: Typst packages only from the vault's `_system/packages` "
            'and local package folders, never downloaded.',
      ],
    ),
  ],
};

/// What `anthorum --help` prints.
String cliHelp() {
  final out = StringBuffer('''Anthorum repository CLI
Anthorum was called TyLog; the command was `tylog`.

Typst package: https://typst.app/universe/package/anthorum
(outside a vault: #import "@preview/anthorum:0.4.0" as anthorum)

`anthorum --version` says which app version this tool belongs to.

Usage:''');
  for (final group in cliCommandGroups.entries) {
    out.write('\n\n${group.key}:');
    for (final command in group.value) {
      for (final line in command.usage) {
        out.write('\n  $line');
      }
      for (final line in command.help) {
        out.write('\n    $line');
      }
    }
  }
  return out.toString();
}

/// `docs/commands.md`, also the website's page `/commands/`.
String commandsMarkdown() {
  final out = StringBuffer('''---
# Generated from packages/anthorum_core/lib/src/command_docs.dart. Do not edit; run `dart run tool/command_docs.dart` in packages/anthorum_core.
title: Commands
description: "Every command of the anthorum command-line tool."
---

Every command of `anthorum`, the command-line tool, as `anthorum --help` shows it. The tool was called `tylog`. `anthorum --version` says which app version it belongs to.
''');
  for (final group in cliCommandGroups.entries) {
    out.write('\n## ${group.key}\n');
    for (final command in group.value) {
      out.write('\n### ${command.name}\n\n```text\n');
      out.write('${command.usage.join('\n')}\n```\n\n');
      out.write('${command.help.join('\n\n')}\n');
    }
  }
  return out.toString();
}

const mcpTableBegin =
    '<!-- tools: generated by `dart run tool/command_docs.dart` -->';
const mcpTableEnd = '<!-- /tools -->';

/// [document] with the table between the two markers made from [tools].
String withMcpToolTable(String document, List<Map<String, Object>> tools) {
  final begin = document.indexOf(mcpTableBegin);
  final end = document.indexOf(mcpTableEnd);
  if (begin < 0 || end < begin) {
    throw const FormatException('Tool table markers are missing');
  }
  String cell(Object? text) =>
      '$text'.replaceAll('|', r'\|').replaceAll('<', r'\<');
  String type(Map schema) => schema['type'] == 'array'
      ? 'array of ${type(schema['items'] as Map)}'
      : '${schema['type']}';
  final table = StringBuffer(
    '| Tool | Arguments | Description |\n| --- | --- | --- |\n',
  );
  for (final tool in tools) {
    final schema = tool['inputSchema'] as Map;
    final required = schema['required'] as List? ?? const [];
    final arguments = [
      for (final entry in (schema['properties'] as Map).entries)
        '`${entry.key}` (${type(entry.value as Map)}'
            '${required.contains(entry.key) ? ', required' : ''})',
    ].join(', ');
    table.writeln(
      '| `${tool['name']}` | ${arguments.isEmpty ? 'None' : arguments} '
      '| ${cell(tool['description'])} |',
    );
  }
  return '${document.substring(0, begin + mcpTableBegin.length)}\n'
      '$table${document.substring(end)}';
}
