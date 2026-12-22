// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/enrich_review.dart';
import 'package:anthorum/widgets/loading.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/settle.dart';

Future<void> _emptyStartup() async {}

const _dayPath = 'daily/2026/10/2026-10-22.typ';
const _day =
    '#import "/_system/tylog.typ" as tylog\n\n'
    '#show: tylog.note.with(id: "2026-10-22", title: "2026-10-22", kind: "daily")\n\n'
    '= 2026-10-22\n\n'
    'Катя приехала, обсудили IADE.\n';

NoteRef _note(
  String id,
  String path,
  String title,
  String kind, {
  List<String> aliases = const [],
}) => NoteRef(
  id: id,
  path: path,
  title: title,
  kind: kind,
  aliases: aliases,
  outgoingLinks: const [],
);

Future<(dynamic, _MemoryStorage)> _mount(
  WidgetTester tester, {
  String dayPath = _dayPath,
  String shown = '',
  String? health,
}) async {
  final storage = _MemoryStorage();
  await storage.writeText('$enrichShownDir/dev1.jsonl', shown);
  if (health != null) {
    await storage.writeText('_system/health/2026-11-04.json', health);
  }
  await storage.writeText(dayPath, _day);
  await storage.writeText(
    'notes/kz.typ',
    '#import "/_system/tylog.typ" as tylog\n\n'
        '#show: tylog.note.with(id: "kz", title: "katiazhavoronkova", kind: "person")\n',
  );
  await storage.writeText(
    'notes/fixit.typ',
    '#import "/_system/tylog.typ" as tylog\n\n'
        '#show: tylog.note.with(id: "fx", title: "fixit")\n',
  );
  await storage.writeText(
    'notes/iade.typ',
    '#import "/_system/tylog.typ" as tylog\n\n'
        '#show: tylog.note.with(id: "iade", title: "IADE", kind: "organization")\n',
  );
  await storage.writeText(
    'notes/x.typ',
    '#import "/_system/tylog.typ" as tylog\n\n'
        '#show: tylog.note.with(id: "x", title: "x", tags: ("design",))\n',
  );
  await storage.writeText(
    enrichMentionsPath(dayPath),
    jsonEncode({
      'schema': 1,
      'note': dayPath,
      'content_sha': enrichContentSha(_day),
      'mentions': [
        {
          'surface': 'Катя',
          'type': 'person',
          'line': 7,
          'hints': ['Katia'],
        },
        {'surface': 'IADE', 'type': 'organization', 'line': 7},
        {'surface': 'Рома', 'type': 'person', 'line': 7},
      ],
      'keywords': ['design'],
      'markers': [
        {'line': 7, 'marker': 'fx'},
      ],
    }),
  );
  await tester.pumpWidget(
    const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
  );
  await tester.pumpAndSettle();
  final dynamic home = tester.state(find.byType(HomeScreen));
  home.vaultRegistry = VaultRegistry(
    File('${Directory.systemTemp.path}/unused-vaults.json'),
    [],
    '',
    deviceId: 'dev1',
  );
  home.workspace.vault = Vault.withStorage(storage);
  home.workspace.index = VaultIndex(
    notesByPath: {
      dayPath: _note(
        dayPath.split('/').last.replaceFirst('.typ', ''),
        dayPath,
        '2026-10-22',
        'daily',
      ),
      'notes/kz.typ': _note(
        'kz',
        'notes/kz.typ',
        'katiazhavoronkova',
        'person',
      ),
      'notes/iade.typ': _note('iade', 'notes/iade.typ', 'IADE', 'organization'),
      'notes/fixit.typ': _note('fx', 'notes/fixit.typ', 'fixit', 'note'),
      'notes/x.typ': NoteRef(
        id: 'x',
        path: 'notes/x.typ',
        title: 'x',
        tags: const ['design'],
        outgoingLinks: const [],
      ),
    },
    backlinksByTarget: const {},
  );
  home.workspace.replaceNote(dayPath, _day);
  home.sourceController.text = _day;
  home.richController.loadSource(_day);
  home.workspace.notifyListeners();
  // The dock count is the enrichment worker's result: once it is there, the
  // things that must not show had their chance.
  await _settle(
    tester,
    () => find
        .descendant(
          of: find.byKey(const ValueKey('today-dock-incoming')),
          matching: find.text(health == null ? '1' : '2'),
        )
        .evaluate()
        .isNotEmpty,
  );
  expect(find.byType(EnrichReview), findsNothing);
  expect(find.byKey(const ValueKey('enrich-day-chip')), findsNothing);
  expect(find.text('1 line to review'), findsNothing);
  expect(find.byKey(const ValueKey('review-lines')), findsNothing);
  expect(find.byKey(const ValueKey('format-fixes')), findsNothing);
  expect(
    find.descendant(
      of: find.byKey(const ValueKey('today-dock-incoming')),
      matching: find.text(health == null ? '1' : '2'),
    ),
    findsOneWidget,
  );
  await _openIncoming(tester);
  return (home, storage);
}

/// Waits for [done], then lets the dock and sheet animations finish.
Future<void> _settle(WidgetTester tester, bool Function() done) async {
  await settleUntil(tester, done, pump: const Duration(milliseconds: 100));
  await tester.pumpAndSettle();
}

/// The Incoming sheet is one lazy list: build the row before asking for it.
/// The dock label also reads "Incoming"; the Incoming sheet's title is the one in a bottom sheet.
Finder _reviewTitle() => find.descendant(
  of: find.byType(BottomSheet),
  matching: find.text('Incoming'),
);

Future<void> _reveal(WidgetTester tester, Finder finder) async {
  // Expand to full height first: dragging the list would otherwise move the
  // sheet before it scrolls.
  final title = _reviewTitle();
  if (title.hitTestable().evaluate().isNotEmpty) {
    await tester.drag(title, const Offset(0, -800));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find.descendant(
      of: find.byKey(const ValueKey('enrich-sheet-scroll')),
      matching: find.byType(Scrollable),
    ),
  );
  await tester.ensureVisible(finder);
}

Future<void> _openIncoming(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('today-dock-incoming')));
  await tester.pumpAndSettle();
  final review = find.byKey(const ValueKey('review-lines'));
  await tester.tap(
    review.evaluate().isNotEmpty
        ? review
        : find.byKey(const ValueKey('incoming-open')),
  );
  // The review may show a progress spinner, which never settles.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  // Every list in the sheet is there once its loading indicator is gone.
  final sheet = find.byKey(const ValueKey('enrich-sheet-scroll'));
  await _settle(
    tester,
    () =>
        sheet.evaluate().isNotEmpty &&
        find
            .descendant(of: sheet, matching: find.byType(LoadingIndicator))
            .evaluate()
            .isEmpty,
  );
}

void main() {
  const header =
      '#import "/_system/tylog.typ" as tylog\n\n'
      '#show: tylog.note.with(id: "2026-10-21", title: "2026-10-21", kind: "daily")\n\n';
  const path = 'daily/2026/10/2026-10-21.typ';

  Future<void> openIncoming(WidgetTester tester) async {
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    await _settle(
      tester,
      () =>
          find.byKey(const ValueKey('enrich-sheet-scroll')).evaluate().isEmpty,
    );
    await _openIncoming(tester);
  }

  testWidgets('Problems buttons say Open page and Edit source', (tester) async {
    final (_, storage) = await _mount(tester);
    await storage.writeText(
      '_system/health/2026-11-04.json',
      jsonEncode({
        'issues': [
          {'path': 'notes/kz.typ', 'code': 'missing-note-header'},
        ],
      }),
    );
    await openIncoming(tester);
    await _reveal(tester, find.text('notes/kz.typ').first);
    expect(find.text('Open page'), findsOneWidget);
    expect(find.text('Edit source'), findsOneWidget);
    expect(find.text('Open'), findsNothing);
    expect(find.text('Open Source'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'a repeated problem shows a count and the fix button says lines',
    (tester) async {
      final (_, storage) = await _mount(tester);
      await storage.writeText(path, '$header## Plan\n## Plan\n');
      Map<String, Object?> issue(int line) => {
        'path': path,
        'code': 'markdown-heading',
        'line': line,
        'original': '## Plan',
        'fix': '== Plan',
        'message': 'A Markdown heading; Typst headings start with =',
      };
      await storage.writeText(
        '_system/health/2026-11-04.json',
        jsonEncode({
          'issues': [issue(5), issue(6)],
        }),
      );
      await openIncoming(tester);
      await _reveal(tester, find.text(path).first);
      expect(find.text('Fix 2 lines'), findsOneWidget);
      expect(
        find.text('A Markdown heading; Typst headings start with = (\u00d72)'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
}

class _MemoryStorage extends VaultStorage {
  final Map<String, Uint8List> _files = {};
  final appended = <String, List<String>>{};

  @override
  Future<void> appendBytes(String path, List<int> bytes) async {
    appended.putIfAbsent(path, () => []).add(utf8.decode(bytes));
    await super.appendBytes(path, bytes);
  }

  final Set<String> _directories = {''};

  @override
  Future<void> createDirectory(String path) async {
    if (path.isEmpty) return;
    final parts = path.split('/');
    for (var i = 1; i <= parts.length; i++) {
      _directories.add(parts.take(i).join('/'));
    }
  }

  @override
  Future<void> delete(String path) async {
    _files.removeWhere((key, _) => key == path || key.startsWith('$path/'));
  }

  @override
  Future<bool> exists(String path) async =>
      _files.containsKey(path) || _directories.contains(path);

  @override
  Future<String> hash(String path) async =>
      sha256.convert(_files[path]!).toString();

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    final prefix = path.isEmpty ? '' : '$path/';
    bool included(String candidate) =>
        candidate.startsWith(prefix) &&
        candidate != path &&
        (recursive || !candidate.substring(prefix.length).contains('/'));
    return [
      for (final directory in _directories)
        if (included(directory))
          VaultStorageEntry(path: directory, isDirectory: true),
      for (final entry in _files.entries)
        if (included(entry.key))
          VaultStorageEntry(
            path: entry.key,
            isDirectory: false,
            size: entry.value.length,
            modified: DateTime.utc(2026, 7, 14),
          ),
    ];
  }

  @override
  Future<Uint8List> readBytes(String path) async => _files[path]!;

  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final bytes = _files[path];
    if (bytes != null) {
      return VaultStorageEntry(
        path: path,
        isDirectory: false,
        size: bytes.length,
        modified: DateTime.utc(2026, 7, 14),
      );
    }
    return _directories.contains(path)
        ? VaultStorageEntry(path: path, isDirectory: true)
        : null;
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    final slash = path.lastIndexOf('/');
    if (slash > 0) await createDirectory(path.substring(0, slash));
    _files[path] = Uint8List.fromList(bytes);
  }
}
