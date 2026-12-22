// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/loading.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/settle.dart';

Future<void> _emptyStartup() async {}

const _dayPath = 'daily/2026/10/2026-10-22.typ';
const _day =
    '#import "/_system/tylog.typ" as tylog\n\n'
    '#show: tylog.note.with(id: "2026-10-22", title: "2026-10-22", kind: "daily")\n\n'
    '= 2026-10-22\n\n'
    'Vo LTE is here.\nVo LTE is useful.\n';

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
  const secondPath = 'daily/2026/10/2026-10-23.typ';
  const thirdPath = 'daily/2026/10/2026-10-24.typ';
  // Real notes carry the import; without it the writer adds it and moves lines.
  const second =
      '#import "/_system/tylog.typ" as tylog\n\n'
      '#show: tylog.note.with(id: "2026-10-23", title: "2026-10-23", kind: "daily")\n\nVo LTE works.\nVo LTE helps.\n';
  const third =
      '#import "/_system/tylog.typ" as tylog\n\n'
      '#show: tylog.note.with(id: "2026-10-24", title: "2026-10-24", kind: "daily")\n\nVo LTE matters.\n';
  await storage.writeText(secondPath, second);
  await storage.writeText(thirdPath, third);
  for (final (path, source, lines) in [
    (dayPath, _day, [7, 8]),
    (secondPath, second, [5, 6]),
    (thirdPath, third, [5]),
  ]) {
    await storage.writeText(
      enrichMentionsPath(path),
      jsonEncode({
        'schema': 1,
        'note': path,
        'content_sha': enrichContentSha(source),
        'mentions': [
          for (final line in lines)
            {'surface': 'Vo LTE', 'type': 'person', 'line': line},
        ],
      }),
    );
  }
  await tester.pumpWidget(
    const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
  );
  await _pump(tester);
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
      dayPath: _note('2026-10-22', dayPath, '2026-10-22', 'daily'),
      secondPath: _note('2026-10-23', secondPath, '2026-10-23', 'daily'),
      thirdPath: _note('2026-10-24', thirdPath, '2026-10-24', 'daily'),
    },
    backlinksByTarget: const {},
  );
  home.workspace.replaceNote(dayPath, _day);
  home.sourceController.text = _day;
  home.richController.loadSource(_day);
  home.workspace.notifyListeners();
  await _pump(tester);
  await _openIncoming(tester);
  return (home, storage);
}

/// Plays the animations out. The fixed time is not a wait for work: whoever
/// needs a result waits for that state.
Future<void> _pump(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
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
  final dock = find.byKey(const ValueKey('today-dock-incoming'));
  await settleUntil(tester, () => dock.evaluate().isNotEmpty);
  await tester.tap(dock);
  await tester.pumpAndSettle();
  final review = find.byKey(const ValueKey('review-lines'));
  final open = find.byKey(const ValueKey('incoming-open'));
  await settleUntil(
    tester,
    () => review.evaluate().isNotEmpty || open.evaluate().isNotEmpty,
  );
  await tester.tap(review.evaluate().isNotEmpty ? review : open);
  // The review may show a progress spinner, which never settles.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await _pump(tester);
  await settleUntil(
    tester,
    () =>
        find
            .byKey(const ValueKey('enrich-sheet-scroll'))
            .evaluate()
            .isNotEmpty &&
        find.byType(LoadingIndicator).evaluate().isEmpty,
  );
}

void main() {
  testWidgets('creating a page links every mention', (tester) async {
    final (home, storage) = await _mount(tester);
    final card = find.byKey(const ValueKey('proposed-card-volte'));
    await _reveal(tester, card);
    expect(card, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('proposed-create-volte')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create').last);
    Future<int> countLinks() async {
      var links = 0;
      for (final path in [
        _dayPath,
        'daily/2026/10/2026-10-23.typ',
        'daily/2026/10/2026-10-24.typ',
      ]) {
        final source = await storage.readText(path);
        links += '#tylog.ref-note('.allMatches(source).length;
      }
      return links;
    }

    // The writes run through the async storage; pump until they land.
    await settleUntilAsync(
      tester,
      () async => await countLinks() >= 5,
      pump: const Duration(milliseconds: 100),
    );
    expect(await countLinks(), 5);
    // indexRevision moves on every per-note index update, so it cannot count
    // full refreshes; the speed is measured on the Mac copy (W72.2 verify).
  });

  testWidgets('creating a page hides the card and shows linking immediately', (
    tester,
  ) async {
    final (_, storage) = await _mount(tester);
    final card = find.byKey(const ValueKey('proposed-card-volte'));
    await _reveal(tester, card);
    expect(card, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('proposed-create-volte')));
    await tester.pumpAndSettle();
    storage.pendingWrites = Completer<void>();
    try {
      await tester.tap(find.text('Create').last);
      await tester.pump();
      expect(card, findsNothing);
      expect(find.textContaining('Linking'), findsWidgets);
    } finally {
      storage.pendingWrites!.complete();
      storage.pendingWrites = null;
      await _pump(tester);
    }
  });

  testWidgets('a note deleted since the proposal does not stop the others', (
    tester,
  ) async {
    final (_, storage) = await _mount(tester);
    await storage.delete('daily/2026/10/2026-10-23.typ');
    final card = find.byKey(const ValueKey('proposed-card-volte'));
    await _reveal(tester, card);
    await tester.tap(find.byKey(const ValueKey('proposed-create-volte')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create').last);
    await settleUntil(tester, () {
      final ledger = storage.appended.entries
          .where((e) => e.key.startsWith(enrichFeedbackDir))
          .expand((e) => e.value)
          .join();
      return card.evaluate().isEmpty &&
          storage
              .text('daily/2026/10/2026-10-24.typ')
              .contains('#tylog.ref-note(') &&
          ledger.contains('"decision":"accept"') &&
          ledger.contains('proposed:volte');
    }, pump: const Duration(milliseconds: 100));
    final third = await storage.readText('daily/2026/10/2026-10-24.typ');
    expect('#tylog.ref-note('.allMatches(third).length, 1);
    final ledger = storage.appended.entries
        .where((e) => e.key.startsWith(enrichFeedbackDir))
        .expand((e) => e.value)
        .join();
    expect(ledger, contains('"decision":"accept"'));
    expect(ledger, contains('proposed:volte'));
    expect(card, findsNothing);
  });
}

class _MemoryStorage extends VaultStorage {
  Completer<void>? pendingWrites;
  final Map<String, Uint8List> _files = {};
  final appended = <String, List<String>>{};

  /// What is in [path] now, empty when there is no file; for a wait.
  String text(String path) => utf8.decode(_files[path] ?? const <int>[]);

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
  Future<Uint8List> readBytes(String path) async =>
      _files[path] ??
      (throw PathNotFoundException(path, const OSError('No such file', 2)));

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
    final pending = pendingWrites;
    if (path.startsWith('daily/') && pending != null) await pending.future;
    final slash = path.lastIndexOf('/');
    if (slash > 0) await createDirectory(path.substring(0, slash));
    _files[path] = Uint8List.fromList(bytes);
  }
}
