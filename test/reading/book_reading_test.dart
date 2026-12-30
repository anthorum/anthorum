// A book in the app: Start reading, Next chapter, Back to the book, Continue
// (ID.63).

import 'dart:io';

import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/book_strip.dart';
import 'package:anthorum/widgets/reading_mode.dart';
import 'package:anthorum_core/anthorum_core.dart' show LocalVaultStorage;
import 'package:anthorum_core/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/temp_dir.dart';

Future<void> _noStartup() async {}

String _note(String id, String kind, String body, {String of = ''}) =>
    '#import "/_system/tylog.typ" as tylog\n\n'
    '#show: tylog.note.with(id: "$id", title: "$id", kind: "$kind"'
    '${of.isEmpty ? '' : ', properties: (part_of: ("[[$of]]",))'})\n\n$body\n';

void main() {
  testWidgets('a book is read chapter by chapter and goes on where it was', (
    tester,
  ) async {
    late Directory dir;
    late LocalVaultStorage storage;
    late VaultIndex index;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('book-reading');
      storage = LocalVaultStorage(dir);
      await storage.writeText('notes/book.typ', _note('Manual', 'book', 'A'));
      for (final n in [1, 2, 3]) {
        await storage.writeText(
          'notes/books/0$n Part.typ',
          _note('Part $n', 'chapter', 'Text of part $n.', of: 'Manual'),
        );
      }
      index = await scanVaultStorage(storage);
    });
    addTearDown(() => deleteTempDir(dir));
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _noStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final workspace = home.workspace;
    workspace.vault = Vault.withStorage(storage);
    workspace.index = index;

    Future<void> settle() async {
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    Future<void> showBook() async {
      home.primaryDestination = 2; // Opened from the Library.
      workspace.note = 'notes/book.typ';
      home.mode = 'normal';
      workspace.notifyListeners();
      await settle();
    }

    await showBook();
    expect(find.text('3 chapters'), findsOneWidget);
    await tester.tap(find.text('Start reading'));
    await settle();
    expect(find.text('Chapter 1 of 3'), findsOneWidget);

    // Short chapters end on the first screen.
    await tester.tap(find.byKey(const Key('reading-next')));
    await settle();
    expect(find.text('Chapter 2 of 3'), findsOneWidget);
    await tester.tap(find.byKey(const Key('reading-next')));
    await settle();
    expect(find.text('Chapter 3 of 3'), findsOneWidget);
    expect(find.byKey(const Key('reading-next')), findsNothing);

    // One Back is enough, however many chapters were read.
    await tester.tap(find.byType(BackButton));
    await settle();
    expect(find.byType(ReadingMode), findsNothing);
    expect(find.byType(BookStrip), findsOneWidget);

    // What another device read counts here too.
    workspace.mergedReading = [
      RecentNote(
        path: 'notes/books/02 Part.typ',
        openedAt: DateTime(2026, 1, 2),
        progress: .4,
      ),
      RecentNote(
        path: 'notes/books/01 Part.typ',
        openedAt: DateTime(2026),
        progress: 1,
      ),
    ];
    workspace.notifyListeners();
    await settle();
    expect(find.text('Chapter 2 of 3'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await settle();
    expect(
      tester.widget<ReadingMode>(find.byType(ReadingMode)).initialProgress,
      .4,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
