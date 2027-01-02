// Every feature has its doors: a command and an MCP tool, or a reason why not
// (FAST.31). A new file in lib/src or a new feature map fails here until
// somebody decides where it belongs.
import 'dart:io';

import 'package:anthorum_core/src/command_docs.dart';
import 'package:test/test.dart';

import '../../bin/mcp.dart' show mcpTools;

/// [files] are under lib/src, [maps] are test/features/*.yaml of the app. A
/// missing door (`cli`, `mcp`) needs its reason (`noCli`, `noMcp`).
typedef Feature = ({
  String name,
  List<String> files,
  List<String> maps,
  String? cli,
  String? noCli,
  String? mcp,
  String? noMcp,
});

Feature _feature(
  String name, {
  List<String> files = const [],
  List<String> maps = const [],
  String? cli,
  String? noCli,
  String? mcp,
  String? noMcp,
}) => (
  name: name,
  files: files,
  maps: maps,
  cli: cli,
  noCli: noCli,
  mcp: mcp,
  noMcp: noMcp,
);

// One task decides which of these get a door.
const _missing = 'missing: FAST.35';

final List<Feature> features = [
  _feature(
    'search',
    files: ['search_index.dart', 'query_needles.dart', 'name_match.dart'],
    maps: ['library'],
    noCli: 'anthorum call search runs the tool',
    mcp: 'search',
  ),
  _feature(
    'flashcards',
    files: ['flashcards.dart'],
    maps: ['flashcards'],
    noCli: 'a person answers on the screen; cards are lines of a page',
    noMcp: 'a person answers on the screen; cards are lines of a page',
  ),
  _feature(
    'lists, saved views and pictures',
    files: [
      'pictures.dart',
      'table/cell_codec.dart',
      'table/column_types.dart',
      'table/csv_codec.dart',
      'table/database_view.dart',
      'table/kind_columns.dart',
      'table/table_data.dart',
      'table/table_source.dart',
      'table/table_query.dart',
      'table/table_settings.dart',
      'table/typst_table.dart',
    ],
    maps: ['databases', 'library'],
    noCli: 'missing: FAST.34',
    noMcp: 'missing: FAST.34',
  ),
  _feature(
    'note editing',
    files: ['note_edit.dart', 'markdown_typst.dart'],
    maps: ['notes'],
    noCli: 'anthorum call edit_note runs the tool',
    mcp: 'edit_note',
  ),
  _feature(
    'page from a file',
    files: ['add_note.dart'],
    cli: 'add-note',
    noMcp: 'by design: a client sends text; edit_note adds it to a page',
  ),
  _feature(
    'page rename',
    files: ['page_requests.dart'],
    cli: 'rename-page',
    mcp: 'rename_page',
  ),
  _feature(
    'page join',
    cli: 'join-pages',
    noMcp: 'by design: it removes a page, so a person does it',
  ),
  _feature(
    'daily page',
    files: ['daily_note.dart', 'date_words.dart'],
    maps: ['journal'],
    noCli: 'anthorum call daily_append runs the tool',
    mcp: 'daily_append',
  ),
  _feature(
    'task list',
    files: [
      'table/task_table.dart',
      'table/task_timeline.dart',
      'task_tools.dart',
    ],
    cli: 'tasks',
    mcp: 'list_tasks',
  ),
  _feature(
    'task changes',
    // A habit is a repeating task; marking it done is its tick for today.
    files: ['habits.dart', 'scanner/task_mutation.dart'],
    cli: 'task',
    mcp: 'update_task',
  ),
  _feature(
    'entities and records',
    files: ['ontology_edit.dart', 'part_of.dart', 'entity_links.dart'],
    maps: ['entities'],
    noCli: 'anthorum call upsert_record runs the tool',
    mcp: 'upsert_record',
  ),
  _feature(
    'domain export',
    files: ['ontology.dart'],
    cli: 'export-domain',
    noMcp: 'no agent needs it: a one-off export',
  ),
  _feature(
    'index',
    files: [
      'index_donor.dart',
      'json_pieces.dart',
      'maintenance.dart',
      'page_reads.dart',
      'scanner.dart',
      'scanner/issues.dart',
      'scanner/link_resolution.dart',
      'link_resolver.dart',
    ],
    cli: 'index',
    noMcp: 'no agent needs it: tools read the box themselves',
  ),
  _feature(
    'learning report',
    files: ['learn_report.dart'],
    cli: 'learn-report',
    mcp: 'learn_report',
  ),
  _feature(
    'vault health',
    files: [
      'duplicate_ids.dart',
      'page_format.dart',
      'problem_codes.dart',
      'validation.dart',
    ],
    maps: ['settings'],
    cli: 'vault-health',
    mcp: 'health_report',
  ),
  _feature(
    'link healing',
    files: [
      'heal_checks.dart',
      'heal_actions.dart',
      'heal_apply.dart',
      'heal_detect.dart',
      'heal_format.dart',
      'heal_page_cards.dart',
      'heal_record.dart',
      'heal_report.dart',
      'heal_run.dart',
    ],
    cli: 'heal',
    noMcp: _missing,
  ),
  _feature(
    'sync merge repair',
    files: ['merge_residue.dart'],
    cli: 'repair-merges',
    noMcp: 'no agent needs it: a repair after a sync merge',
  ),
  _feature(
    'renames and header repair',
    files: [
      'namespace_plan.dart',
      'scanner/header_repair.dart',
      'scanner/rename_helper.dart',
      'scanner/link_retarget.dart',
    ],
    noCli: _missing,
    noMcp: _missing,
  ),
  _feature(
    'article links',
    files: ['article_links.dart'],
    noCli: _missing,
    noMcp: _missing,
  ),
  _feature(
    'mentions',
    files: [
      'enrich.dart',
      'enrich_feedback.dart',
      'enrich_day.dart',
      'enrich_mentions.dart',
      'enrich_alias.dart',
      'enrich_cards.dart',
      'enrich_skipped.dart',
      'lessons.dart',
      'proposal_origin.dart',
      'proposed_entities.dart',
    ],
    cli: 'migrate-mentions',
    mcp: 'propose_mention',
  ),
  _feature(
    'Incoming',
    files: ['attention.dart'],
    noCli: 'anthorum call incoming_list runs the tool',
    mcp: 'incoming_list',
  ),
  _feature(
    'link model checks',
    files: ['eval_links.dart', 'slm_readiness.dart'],
    cli: 'eval-links',
    noMcp: 'no agent needs it: measures the local model',
  ),
  _feature(
    'link status marks',
    files: ['link_status.dart'],
    noCli: _missing,
    noMcp: _missing,
  ),
  _feature(
    'topic clusters',
    files: ['cluster_snapshot.dart', 'cluster_step.dart', 'clusters.dart'],
    cli: 'cluster',
    noMcp: _missing,
  ),
  _feature(
    'graph view',
    files: ['graph.dart', 'knowledge.dart', 'origin.dart', 'voronoi.dart'],
    maps: ['graph'],
    cli: 'graph export',
    mcp: 'explore',
  ),
  _feature(
    'graph claims',
    files: [
      'graph_claims.dart',
      'claim.dart',
      'graph_explore.dart',
      'graph_export.dart',
      'graph_note_claims.dart',
      'graph_paths.dart',
    ],
    cli: 'explore',
    mcp: 'explore',
  ),
  _feature(
    'code map',
    files: [
      'graph_repo_claims.dart',
      'doc_edges.dart',
      'native_edges.dart',
      'repo_checkout.dart',
      'repo_map.dart',
      'repo_file.dart',
      'script_edges.dart',
    ],
    cli: 'repo-map',
    mcp: 'repo_map',
  ),
  _feature(
    'tree of sizes (disk space, dead code)',
    files: ['size_tree.dart'],
    noCli: 'the shared format; its two commands come with RC.89',
    noMcp: 'the shared format; its two commands come with RC.89',
  ),
  _feature(
    'disk space',
    files: ['disk_space.dart'],
    cli: 'disk-space',
    noMcp: 'it reads folders outside the vault; agents run the command',
  ),
  _feature(
    'year recap',
    files: ['year_recap.dart'],
    cli: 'recap',
    noMcp: 'private: the numbers are for the person, not for an agent',
  ),
  _feature(
    'tests that reach a file',
    files: ['test_reach.dart'],
    cli: 'explore',
    noMcp: 'no agent needs it: it reads a checkout',
  ),
  _feature(
    'dead code',
    files: [
      'dead_code.dart',
      'dead_code_report.dart',
      'dead_members.dart',
      'call_sites.dart',
      'dart_members.dart',
    ],
    cli: 'dead-code',
    noMcp: 'no agent needs it: it reads a checkout',
  ),
  _feature(
    'total audit of a checkout',
    files: [
      'audit.dart',
      'audit_findings.dart',
      'feature_list.dart',
      'file_users.dart',
    ],
    cli: 'audit',
    noMcp: 'no agent needs it: it reads a checkout',
  ),
  _feature(
    'agent memory',
    files: [
      'agent_facts.dart',
      'fact_store.dart',
      'fact_write.dart',
      'passages.dart',
    ],
    cli: 'recall',
    mcp: 'recall',
  ),
  _feature(
    'corrections reach every agent',
    files: ['corrections.dart', 'held_facts.dart', 'standing_claims.dart'],
    cli: 'corrections',
    mcp: 'corrections',
  ),
  _feature(
    'agents propose changes to notes',
    files: ['agent_edits.dart'],
    cli: 'proposals',
    noMcp: 'by design: the write tools propose, only a person accepts',
  ),
  _feature(
    'work log',
    files: ['session_log.dart'],
    cli: 'session-log',
    mcp: 'save_conversation',
  ),
  _feature(
    'short commands',
    files: ['short_commands.dart'],
    noCli: 'anthorum call short_commands runs the tool',
    mcp: 'short_commands',
  ),
  _feature(
    'boards and diagrams',
    files: [
      'board.dart',
      'board_arrange.dart',
      'board_ink.dart',
      'board_stroke.dart',
      'board_palette.dart',
      'diagram/board_print.dart',
      'diagram/board_source.dart',
      'diagram/edge_style.dart',
      'diagram/er_board.dart',
      'diagram/group_layout.dart',
      'diagram/layers_layout.dart',
      'diagram/mermaid/chart.dart',
      'diagram/mermaid/class.dart',
      'diagram/mermaid/er.dart',
      'diagram/mermaid/fences.dart',
      'diagram/mermaid/flowchart.dart',
      'diagram/mermaid/gantt.dart',
      'diagram/mermaid/journey.dart',
      'diagram/mermaid/mermaid_board.dart',
      'diagram/mermaid/mindmap.dart',
      'diagram/mermaid/parse.dart',
      'diagram/mermaid/sequence.dart',
      'diagram/mermaid/state.dart',
      'diagram/mermaid/text.dart',
      'diagram/mermaid/timeline.dart',
      'diagram/mermaid/usecase.dart',
      'diagram/uml.dart',
    ],
    maps: ['whiteboard'],
    noCli: _missing,
    noMcp: _missing,
  ),
  _feature(
    'family tree',
    files: [
      'diagram/family_cards.dart',
      'diagram/family_layout.dart',
      'diagram/family_life_lines.dart',
      'diagram/family_notes.dart',
      'diagram/family_pack.dart',
      'diagram/family_table.dart',
      'diagram/family_view.dart',
    ],
    maps: ['family_tree'],
    noCli: 'missing: FAST.34',
    noMcp: 'missing: FAST.34',
  ),
  _feature(
    'documents',
    files: [
      'document_status.dart',
      'document_templates.dart',
      'typst_projects.dart',
    ],
    maps: ['documents'],
    noCli: _missing,
    noMcp: _missing,
  ),
  _feature(
    'review',
    files: ['annotations.dart', 'review_package.dart', 'scanner/passages.dart'],
    maps: ['documents'],
    cli: 'review-build',
    noMcp: _missing,
  ),
  _feature('reports', files: ['report.dart'], noCli: _missing, noMcp: _missing),
  _feature(
    'sharing',
    files: ['age.dart', 'share.dart'],
    maps: ['sharing'],
    cli: 'share-build',
    noMcp: _missing,
  ),
  _feature(
    'screenshot drops',
    files: ['family_drops.dart'],
    maps: ['sharing'],
    noCli: 'device only: a phone sends its screenshots',
    noMcp: 'no agent needs it: people send screenshots',
  ),
  _feature(
    'group spaces',
    files: ['group_space.dart'],
    maps: ['sharing', 'vaults'],
    cli: 'group-sync-build',
    noMcp: _missing,
  ),
  _feature(
    'class packs',
    files: ['class_pack.dart'],
    cli: 'pack-build',
    noMcp: _missing,
  ),
  _feature(
    'extensions',
    files: [
      'extension_registry.dart',
      'extension_settings.dart',
      'module_pack.dart',
      'pack_build.dart',
    ],
    maps: ['extensions'],
    cli: 'pack-validate',
    noMcp: _missing,
  ),
  _feature(
    'AI setup',
    files: ['ai_pack.dart'],
    maps: ['ai'],
    cli: 'ai-pack',
    noMcp: 'no agent needs it: the owner picks their servers',
  ),
  _feature(
    'loans',
    files: ['loan.dart', 'loan_accept.dart', 'loan_due.dart'],
    cli: 'loans',
    noMcp: _missing,
  ),
  _feature(
    'book import',
    files: [
      'books/book_pages.dart',
      'books/book_source.dart',
      'books/epub.dart',
      'books/fb2.dart',
      'books/markup.dart',
      'books/mobi.dart',
      'books/pdf_reflow.dart',
      'books/read_book.dart',
    ],
    maps: ['extensions'],
    noCli: _missing,
    noMcp: _missing,
  ),
  _feature(
    'book highlights',
    files: ['highlights_import.dart'],
    maps: ['extensions'],
    noCli: _missing,
    noMcp: _missing,
  ),
  _feature(
    'calendar file',
    files: ['calendar_export.dart'],
    noCli: _missing,
    noMcp: _missing,
  ),
  _feature(
    'contact import',
    files: ['import_contacts.dart'],
    cli: 'import-contacts',
    noMcp: _missing,
  ),
  _feature(
    'scanner',
    files: ['scan_archive.dart'],
    maps: ['scanner'],
    noCli: 'device only: needs the camera',
    noMcp: _missing,
  ),
  _feature(
    'password and folder lock',
    files: ['folder_lock.dart'],
    maps: ['lock'],
    noCli: _missing,
    noMcp: 'no agent needs it: it takes the password',
  ),
  _feature(
    'a project in its own vault',
    files: ['project_vault.dart'],
    cli: 'project-move',
    noMcp: 'a person confirms the list; it moves many pages at once',
  ),
  _feature(
    'vaults',
    files: ['app_paths.dart', 'rename_vault.dart', 'sample_vault.dart'],
    maps: ['vaults'],
    cli: 'init',
    noMcp: 'no agent needs it: the server runs in one vault',
  ),
  _feature(
    'links to other vaults',
    files: ['mounts.dart'],
    noCli: _missing,
    noMcp: _missing,
  ),
  _feature(
    'editors',
    files: ['language_server.dart', 'preview_server.dart'],
    cli: 'lsp',
    noMcp: 'no agent needs it: serves a person\'s editor',
  ),
  _feature(
    'note in the terminal',
    files: ['terminal_render.dart'],
    cli: 'show',
    mcp: 'get_note',
  ),
  _feature(
    'news desk',
    files: ['news_desk.dart'],
    maps: ['news'],
    noCli: _missing,
    noMcp: _missing,
  ),
  _feature(
    'updates',
    files: ['cli_install.dart'],
    maps: ['updates'],
    noCli: 'device only: the app installs its own updates',
    noMcp: 'no agent needs it: the app updates itself',
  ),
  _feature('calendars', maps: ['calendars'], noCli: _missing, noMcp: _missing),
  _feature(
    'sync conflicts',
    files: ['scanner/call_merge.dart'],
    maps: ['conflicts'],
    noCli: _missing,
    noMcp: 'no agent needs it: a person picks the copy',
  ),
  _feature(
    'device sync',
    maps: ['devices'],
    noCli: 'device only: pairs the app with a device',
    noMcp: 'no agent needs it: the app syncs by itself',
  ),
  _feature(
    'Nextcloud sync',
    files: ['image_identity.dart'],
    maps: ['nextcloud'],
    noCli: 'device only: the app signs in and syncs',
    noMcp: 'no agent needs it: the app syncs by itself',
  ),
];

/// Files in lib/src that many features use, or that are not one themselves.
const helpers = <String, String>{
  'ascii_tree.dart': 'reads a drawn folder tree',
  'chunked_list.dart': 'a list kept in small blocks',
  'cli_typst_inspector.dart': 'runs the Typst command',
  'command_docs.dart': 'the help text and the pages made from it',
  'file_types.dart': 'names of the own file types, new and old',
  'helper_name.dart': 'the helper name in notes, new and old',
  'nfc.dart': 'one spelling for accents in file names',
  'note_files.dart': 'reads the notes of a vault on disk and backs pages up',
  'typst_run.dart': 'runs typst and stops it when a page never ends',
  'record_write.dart': 'writes of the agent tools and their log',
  'models.dart': 'shared data types',
  'settings_file.dart': 'reads a settings file without losing a damaged one',
  'shown_typst.dart': 'the part of a page that Typst draws',
  'storage.dart': 'file access',
  'tree_layout.dart': 'shared tree layout',
  'typst_engine.dart': 'Typst compiler interface',
  'values.dart': 'shared value parsing',
  'removed_by_hand.dart': 'tells sync that a person deleted many files',
  'unnamed_files.dart': 'files that no page names, for a delete or a move',
  'vault.dart': 'vault paths and setup',
  'program_writes.dart': 'which page texts a program wrote, for sync',
  'write_turns.dart': 'one writer at a time for each file',
};

// This table grows with every core graph function (docs/graph-format.md section 7).
const List<({String function, String cli, String? mcp})> doors = [
  (function: 'checkClaims', cli: 'graph check', mcp: null),
  // Repo map claims are written whenever `repo-map` saves into a vault.
  (function: 'writeRepoMapClaims', cli: 'repo-map', mcp: null),
  (function: 'repoMapFreshness', cli: 'repo-map', mcp: 'repo_map'),
  // No MCP tool until `explore` (GF.4).
  (function: 'allClaims', cli: 'graph claims', mcp: null),
  (function: 'exploreGraph', cli: 'explore', mcp: 'explore'),
  // GT.1: `--to`, `--near`; MCP through explore's `to` and `near`.
  (function: 'wayText', cli: 'explore', mcp: 'explore'),
  (function: 'closeText', cli: 'explore', mcp: 'explore'),
  // RC.89: reads a checkout, so no MCP tool.
  (function: 'findDeadCode', cli: 'dead-code', mcp: null),
  // FAST.49: reads a checkout, so no MCP tool.
  (function: 'auditLedger', cli: 'audit', mcp: null),
  // GF.4b: agents propose decisions; recall answers as of a day.
  (function: 'checkFactProposal', cli: 'facts propose', mcp: 'remember'),
  (function: 'factIsMemoryOn', cli: 'recall', mcp: 'recall'),
  // GF.6: exports; MCP through explore's `format` (no new tool).
  (function: 'exportClaims', cli: 'graph export', mcp: 'explore'),
];

/// Commands that are no feature's door above. A new command is not added here
/// without its tool or the reason why agents have none.
const otherCommands = {
  'cluster-diff': 'compares two saved runs of cluster',
  'rename-helper': 'a one-off change of the whole vault',
  'clean-legacy': 'a one-off change of the whole vault',
  'export': 'writes files outside the vault',
  'share-open': 'takes a password',
  'review-open': 'opens a file from outside the vault',
  'group-sync-open': 'takes a password',
  'pack-vault': 'packs a vault for the maker of an extension',
  'doctor': 'health_report',
  'dedupe': 'removes files, so a person does it',
  'slm-readiness': 'measures the local model',
  'mcp': 'starts the server',
  'call': 'runs any tool',
  'preview': 'serves a person\'s editor',
};

/// Features that may say "no agent needs it". The words are easy to write and
/// nobody reads them again: page rename had them on the day it got its
/// command, and the owner found the gap at the release (30 Dec 2026). A new
/// feature gets its tool, names the task that adds it, or is `by design`,
/// `device only` or `private`.
const _settled = {
  'domain export',
  'index',
  'sync merge repair',
  'link model checks',
  'tests that reach a file',
  'dead code',
  'total audit of a checkout',
  'screenshot drops',
  'AI setup',
  'password and folder lock',
  'vaults',
  'editors',
  'updates',
  'sync conflicts',
  'device sync',
  'Nextcloud sync',
};

final _reason = RegExp(r'^missing: [A-Z]+\.\d+[a-z]?$');

void main() {
  final root = Directory.current;
  final cli = File('${root.path}/bin/anthorum.dart').readAsStringSync();
  final tools = {for (final tool in mcpTools) tool['name']};
  final core = Directory('${root.path}/lib/src');
  final coreFiles = core
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();
  final sources = {
    for (final file in coreFiles)
      file.path.substring(core.path.length + 1).replaceAll(r'\', '/'),
  };
  final maps = {
    for (final file in Directory(
      '${root.path}/../../test/features',
    ).listSync().whereType<File>())
      if (file.uri.pathSegments.last case final String name
          when name.endsWith('.yaml') && name != 'index.yaml')
        name.substring(0, name.length - '.yaml'.length),
  };

  void expectCommand(String command) {
    expect(cli, contains("'${command.split(' ').first}' =>"));
    final [name, ...rest] = command.split(' ');
    final usage = [
      for (final entry in cliCommandGroups.values.expand((group) => group))
        if (entry.name == name) ...entry.usage,
    ];
    expect(usage, anyElement(stringContainsInOrder([name, ...rest])));
  }

  test('every core file belongs to one feature or is a helper', () {
    final named = [
      for (final feature in features) ...feature.files,
      ...helpers.keys,
    ];
    final seen = <String>{};
    expect(
      [
        for (final file in named)
          if (!seen.add(file)) file,
      ],
      isEmpty,
      reason: 'named twice',
    );
    expect(
      sources.difference(seen),
      isEmpty,
      reason: 'add each new file to a feature or to helpers in this test',
    );
    expect(seen.difference(sources), isEmpty, reason: 'no such file');
    expect(helpers.values, everyElement(isNotEmpty));
  });

  test('every feature map of the app belongs to a feature', () {
    final named = {for (final feature in features) ...feature.maps};
    expect(maps.difference(named), isEmpty, reason: 'name it in a feature');
    expect(named.difference(maps), isEmpty, reason: 'no such map');
  });

  test('every command is a door or says what agents have instead', () {
    final named = {
      for (final feature in features) ?feature.cli?.split(' ').first,
      for (final door in doors) door.cli.split(' ').first,
    };
    expect(
      {
        for (final group in cliCommandGroups.values)
          for (final command in group) command.name,
      }.difference(named),
      otherCommands.keys.toSet(),
      reason: 'give the command a feature of its own in this test',
    );
  });

  test('"no agent needs it" is not said of a new feature', () {
    expect({
      for (final feature in features)
        if (feature.noMcp?.startsWith('no agent') ?? false) feature.name,
    }, _settled);
  });

  for (final feature in features) {
    test('${feature.name} has its doors or says why not', () {
      for (final (door, reason) in [
        (feature.cli, feature.noCli),
        (feature.mcp, feature.noMcp),
      ]) {
        expect(
          door == null,
          reason != null,
          reason: 'give a door or a reason, not both',
        );
        if (reason == null) continue;
        expect(reason, isNotEmpty);
        if (reason.startsWith('missing')) {
          expect(reason, matches(_reason));
        }
      }
      if (feature.cli case final String command) expectCommand(command);
      if (feature.mcp case final String name) expect(tools, contains(name));
    });
  }

  final coreText = coreFiles.map((f) => f.readAsStringSync()).join('\n');
  for (final door in doors) {
    test('${door.function} is exposed through ${door.cli}', () {
      expectCommand(door.cli);
      expect(coreText, contains('${door.function}('));
      if (door.mcp case final String name) expect(tools, contains(name));
    });
  }
}
