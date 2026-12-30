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

  testWidgets('Next chapter keeps each long chapter at its own place', (
    tester,
  ) async {
    late Directory dir;
    late LocalVaultStorage storage;
    late VaultIndex index;
    final text = List.filled(120, 'A line of a long chapter.').join('\n\n');
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('book-long');
      storage = LocalVaultStorage(dir);
      await storage.writeText('notes/book.typ', _note('Manual', 'book', 'A'));
      for (final n in [1, 2, 3]) {
        await storage.writeText(
          'notes/books/0$n Part.typ',
          _note('Part $n', 'chapter', text, of: 'Manual'),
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
    final registry = VaultRegistry(
      File('${dir.path}/vaults.json'),
      [const VaultEntry(id: 'mine', name: 'My notes', path: '/nowhere')],
      'mine',
    );
    home.vaultRegistry = registry;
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

    ScrollPosition position() => tester
        .widget<SingleChildScrollView>(find.byKey(const Key('reading-scroll')))
        .controller!
        .position;
    double place() => position().pixels / position().maxScrollExtent;
    Future<void> scrollTo(double fraction) async {
      expect(position().maxScrollExtent, greaterThan(600));
      position().jumpTo(position().maxScrollExtent * fraction);
      await settle();
    }

    String chapter(int n) => 'notes/books/0$n Part.typ';
    RecentNote? kept(int n) => registry.entries.single.recent
        .where((r) => r.path == chapter(n))
        .firstOrNull;
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await settle();
    }

    final next = find.byKey(const Key('reading-next'));

    home.primaryDestination = 2;
    workspace.note = 'notes/book.typ';
    home.mode = 'normal';
    workspace.notifyListeners();
    await settle();
    await tap(find.text('Start reading'));
    expect(next, findsNothing);
    await scrollTo(1);
    await tap(next);
    expect(find.text('Chapter 2 of 3'), findsOneWidget);
    expect(position().pixels, 0);
    expect(kept(1)!.progress, 1);
    expect(kept(1)!.finished, isTrue);
    expect(kept(2)!.finished, isFalse);

    await scrollTo(.5);
    await tap(find.byType(BackButton));
    expect(kept(2)!.progress, closeTo(.5, .01));
    expect(kept(2)!.finished, isFalse);
    expect(kept(3), isNull);

    await tap(find.text('Continue'));
    expect(find.text('Chapter 2 of 3'), findsOneWidget);
    expect(place(), closeTo(.5, .01));

    // The next chapter has a place already.
    workspace.mergedReading = [
      RecentNote(path: chapter(3), openedAt: DateTime(2026), progress: .3),
    ];
    await scrollTo(1);
    await tap(next);
    expect(find.text('Chapter 3 of 3'), findsOneWidget);
    expect(place(), closeTo(.3, .01));
    expect(kept(2)!.finished, isTrue);
    expect(kept(3)!.finished, isFalse);

    await tap(find.byType(BackButton));
    expect(kept(3)!.progress, closeTo(.3, .01));
    expect(kept(3)!.finished, isFalse);
    await tap(find.text('Continue'));
    expect(find.text('Chapter 3 of 3'), findsOneWidget);
    expect(place(), closeTo(.3, .01));
    await tester.pumpWidget(const SizedBox());
  });
}
