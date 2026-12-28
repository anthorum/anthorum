import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum_flashcards/src/flashcards_screen.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// A vault in memory: real files would keep a widget test waiting.
/// With [readOnly] every write fails, as in a shared vault.
class MemoryVaultStorage extends Fake implements VaultStorage {
  @override
  Object get syncIdentity => this;

  final files = <String, String>{};
  bool readOnly = false;

  @override
  Future<bool> exists(String path) async =>
      files.keys.any((file) => file == path || file.startsWith('$path/'));

  @override
  Future<String> readText(String path) async => files[path]!;

  @override
  Future<Uint8List> readBytes(String path) async => utf8.encode(files[path]!);

  @override
  Future<void> writeText(String path, String value) async =>
      files[path] = value;

  @override
  Future<void> createDirectory(String path) async {
    if (readOnly) throw StateError('read only');
  }

  @override
  Future<void> appendBytes(String path, List<int> bytes) async =>
      files[path] = '${files[path] ?? ''}${utf8.decode(bytes)}';

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async => [
    for (final file in files.keys)
      if (file.startsWith('$path/'))
        VaultStorageEntry(path: file, isDirectory: false),
  ];
}

/// A page of three cards.
const flashcardLines =
    '- bom dia :: good morning\n'
    '- obrigado :: thank you\n'
    '- até amanhã :: see you tomorrow';

/// Shows Flashcards over a vault with one page, on 24 December 2026 unless
/// [clock] says otherwise.
Future<VaultStorage> pumpFlashcards(
  WidgetTester tester, {
  ThemeData? theme,
  String lines = flashcardLines,
  VaultStorage? storage,
  DateTime Function()? clock,
  ValueChanged<String>? onOpenPage,
}) async {
  final vault = storage ?? MemoryVaultStorage();
  await vault.writeText('notes/week-1.typ', '= Portuguese\n\n$lines\n');
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      home: FlashcardsScreen(
        // A new round, not the state of the last one.
        key: UniqueKey(),
        storage: vault,
        notes: const [
          NoteRef(
            id: 'week-1',
            path: 'notes/week-1.typ',
            title: 'Portuguese, week 1',
            outgoingLinks: [],
            tags: ['flashcards'],
          ),
        ],
        device: 'phone',
        onOpenPage: onOpenPage ?? (_) {},
        clock: clock ?? () => DateTime(2026, 12, 24, 9),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return vault;
}

/// Turns the card on screen and answers it.
Future<void> answerFlashcard(WidgetTester tester, String answer) async {
  await tester.tap(find.text('Show answer'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(answer));
  await tester.pumpAndSettle();
}
