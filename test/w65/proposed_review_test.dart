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
import 'package:anthorum/widgets/loading.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/settle.dart';

Future<void> _emptyStartup() async {}

const _dayPath = 'daily/2026/10/2026-10-22.typ';
const _day =
    '#import "/_system/tylog.typ" as tylog\n\n'
    '#show: tylog.note.with(id: "2026-10-22", title: "2026-10-22", kind: "daily")\n\n'
    '= 2026-10-22\n\n'
    'Stravinsky wrote music.\n';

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
  const second =
      '#show: tylog.note.with(id: "2026-10-23", title: "2026-10-23", kind: "daily")\n\nStravinsky played.\n';
  await storage.writeText(secondPath, second);
  for (final (path, source, line) in [
    (dayPath, _day, 7),
    (secondPath, second, 3),
  ]) {
    await storage.writeText(
      enrichMentionsPath(path),
      jsonEncode({
        'schema': 1,
        'note': path,
        'content_sha': enrichContentSha(source),
        'mentions': [
          {'surface': 'Stravinsky', 'type': 'person', 'line': line},
        ],
      }),
    );
  }
  await tester.pumpWidget(
    const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
  );
  // Let the app's start come to rest before the vault replaces it.
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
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
    },
    backlinksByTarget: const {},
  );
  home.workspace.replaceNote(dayPath, _day);
  home.sourceController.text = _day;
  home.richController.loadSource(_day);
  home.workspace.notifyListeners();
  await _settle(
    tester,
    () =>
        find.byKey(const ValueKey('today-dock-incoming')).evaluate().isNotEmpty,
  );
  await _openIncoming(tester);
  return (home, storage);
}

/// Waits for [done] and for what it starts to come to rest.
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
  testWidgets('rejecting a weekly proposal records it and hides it', (
    tester,
  ) async {
    final (_, storage) = await _mount(tester);
    final card = find.byKey(const ValueKey('proposed-card-stravinsky'));
    await _reveal(tester, card);
    expect(card, findsOneWidget);
    final shown = await loadEnrichShown(storage);
    expect(
      shown.where((row) => row.entity == 'proposed:stravinsky'),
      hasLength(1),
    );
    expect(
      find.descendant(
        of: card,
        matching: find.textContaining(
          'Stravinsky wrote music.',
          findRichText: true,
        ),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('proposed-more-stravinsky')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('proposed-reject-stravinsky')));
    await settleUntilAsync(
      tester,
      () async =>
          card.evaluate().isEmpty &&
          (await loadEnrichFeedback(
            storage,
          )).any((row) => row.entity == 'proposed:stravinsky' && !row.accepted),
      pump: const Duration(milliseconds: 100),
    );
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    final rows = await loadEnrichFeedback(storage);
    expect(
      rows.where((row) => row.entity == 'proposed:stravinsky' && !row.accepted),
      hasLength(1),
    );
  });

  testWidgets('creating a weekly proposal links both daily notes', (
    tester,
  ) async {
    final (_, storage) = await _mount(tester);
    final card = find.byKey(const ValueKey('proposed-card-stravinsky'));
    await _reveal(tester, card);
    await tester.tap(find.byKey(const ValueKey('proposed-create-stravinsky')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create').last);
    await settleUntilAsync(
      tester,
      () async =>
          card.evaluate().isEmpty &&
          (await storage.readText(_dayPath)).contains('#tylog.ref-note(') &&
          (await storage.readText(
            'daily/2026/10/2026-10-23.typ',
          )).contains('#tylog.ref-note(') &&
          (await loadEnrichFeedback(
            storage,
          )).any((row) => row.entity == 'proposed:stravinsky' && row.accepted),
      pump: const Duration(milliseconds: 100),
    );
    await tester.pumpAndSettle();
    expect(await storage.readText(_dayPath), contains('#tylog.ref-note('));
    expect(
      await storage.readText('daily/2026/10/2026-10-23.typ'),
      contains('#tylog.ref-note('),
    );
    expect(card, findsNothing);
    final accepted = (await loadEnrichFeedback(
      storage,
    )).where((row) => row.entity == 'proposed:stravinsky' && row.accepted);
    expect(accepted, hasLength(1));
    expect(accepted.single.context, containsAll(['type:person', 'src:daily']));
  });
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
