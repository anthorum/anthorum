import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/favorites.dart';
import 'package:anthorum/sample_vault.dart';
import 'package:anthorum/saved_searches.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

const _folder = 'assets/sample_vault';

Map<String, Uint8List> _onDisk() => {
  for (final file in Directory(
    _folder,
  ).listSync(recursive: true).whereType<File>())
    file.path.replaceAll(r'\', '/').substring(_folder.length + 1): file
        .readAsBytesSync(),
};

/// The sample vault teaches a new person: what it says must be there.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // New Year's Eve: days on both sides fall into other months and years.
  final today = DateTime(2026, 12, 31);
  late Directory root;
  late LocalVaultStorage storage;
  late VaultIndex index;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('anthorum_sample_');
    storage = LocalVaultStorage(root);
    await writeSampleVault(storage, _onDisk(), today: today);
    index = await scanVaultStorage(storage);
  });
  tearDownAll(() => deleteTempDir(root));

  test('days count from today', () {
    expect(
      sampleDates('__iso_m0__ __iso_p1__ __ymd_m31__ __ym_p1__', today),
      '2026-12-31 2027-01-01 20261130 2027/01',
    );
  });

  test('the app ships every file of the sample', () async {
    expect((await loadSampleVault()).keys.toSet(), _onDisk().keys.toSet());
  });

  test('no date or link is left open', () {
    for (final file in root.listSync(recursive: true).whereType<File>()) {
      expect(file.path, isNot(contains('__')));
      if (RegExp(r'\.(typ|json|yml|csv)$').hasMatch(file.path)) {
        final text = file.readAsStringSync();
        expect(
          text,
          isNot(matches(RegExp('__(iso|ym|ymd)_'))),
          reason: file.path,
        );
        expect(text, isNot(contains('[[')), reason: file.path);
      }
    }
  });

  test('every page reads without a problem', () {
    expect([
      for (final problem in index.problems)
        // Without the Typst engine every note reports metadata-fallback.
        if (problem.code != 'metadata-fallback') problem.toJson(),
    ], isEmpty);
    expect(index.notes.map((n) => n.id).toSet(), hasLength(index.notes.length));
  });

  test('every link and file of the sample is there', () async {
    final ids = {for (final note in index.notes) note.id};
    final parts = RegExp(r'ref-note\("([^"]+)"(?:, heading: "([^"]+)")?');
    final files = RegExp(r'"/(assets/[^"]+)"');
    for (final note in index.notes) {
      final text = await storage.readText(note.path);
      for (final match in parts.allMatches(text)) {
        expect(ids, contains(match[1]), reason: note.path);
        if (match[2] case final heading?) {
          final target = index.notes.firstWhere((n) => n.id == match[1]);
          expect(
            await storage.readText(target.path),
            contains('\n== $heading\n'),
          );
        }
      }
      for (final match in files.allMatches(text)) {
        expect(await storage.exists(match[1]!), isTrue, reason: match[1]);
      }
    }
    for (final id in await FavoritesStore(storage).load()) {
      expect(ids, contains(id));
    }
    expect(await SavedSearchStore(storage).load(), hasLength(1));
  });

  test('it shows every kind of content and every task state', () {
    expect(
      index.notes.map((n) => n.kind).toSet(),
      containsAll([
        'daily',
        'note',
        'project',
        'person',
        'place',
        'organization',
        'event',
        'idea',
        'article',
        'paper',
        'audio',
        'screenshot',
      ]),
    );
    expect(index.tasks.map((t) => t.status).toSet(), {
      'todo',
      'doing',
      'done',
      'cancelled',
    });
    final journal = index.notes.where((n) => n.kind == 'daily');
    expect(
      journal.map((n) => n.path),
      contains('daily/2026/12/2026-12-31.typ'),
    );
  });

  test('boards point at pages of the sample', () async {
    final ids = {for (final note in index.notes) note.id};
    for (final name in ['spring-planting', 'garden-sketch']) {
      final board = Board.fromJson(
        jsonDecode(await storage.readText('boards/$name.board.json'))
            as Map<String, Object?>,
      );
      if (board.scopeEntity case final entity?) expect(ids, contains(entity));
      for (final card in board.cards) {
        if (card.type == 'entity') expect(ids, contains(card.ref));
      }
      final cards = {for (final card in board.cards) card.id};
      for (final edge in board.edges) {
        expect(cards, containsAll([edge.from, edge.to]));
      }
    }
  });

  test('only the extensions the tour uses are on', () async {
    final choices = await readExtensionChoices(storage);
    expect(choices, {'family': true, 'flashcards': true, 'research': true});
  });
}
