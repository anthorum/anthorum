import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart' show VaultIndex, scanNote;
import 'package:anthorum/exit_request.dart';
import 'package:anthorum/vault.dart' show Vault;
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:material_ui/material_ui.dart';

import '../support/journal_vault.dart';
import 'support/home.dart';

void main() {
  testWidgets('what was typed in Source is there after Preview and Edit', (
    tester,
  ) async {
    final (home, _) = await openJournal(tester, days: {0: 'Morning'});
    await setViewMode(tester, 'Source');
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byWidgetPredicate(
        (w) => w is TextField && w.controller == home.sourceController,
      ),
      'Morning, typed in the source',
    );
    await tester.pump(const Duration(milliseconds: 500));
    await setViewMode(tester, 'Preview');
    await tester.pump(const Duration(milliseconds: 500));
    await setViewMode(tester, 'Edit');
    await tester.pumpAndSettle();
    expect(home.richController.text, contains('typed in the source'));
    await tester.pump(const Duration(seconds: 1));
  });

  for (final close in [false, true]) {
    testWidgets(
      close
          ? 'a detail typed in stays when Details is hidden'
          : 'a detail typed in stays on its page when another opens',
      (tester) async {
        String page(String id) =>
            '#import "/_system/anthorum.typ" as anthorum\n\n'
            '#show: anthorum.note.with(id: "$id", title: "Title $id", '
            'kind: "person", properties: ("city": "Porto"))\n\nHello\n';
        final (home, storage) = await openJournal(tester, days: {0: 'A day.'});
        // The open or closed Details are kept by page id.
        final ids = ['typed-a-$close', 'typed-b-$close'];
        for (final id in ids) {
          await storage.writeText('notes/$id.typ', page(id));
        }
        home.workspace.index = VaultIndex(
          notesByPath: {
            for (final id in ids)
              'notes/$id.typ': scanNote('notes/$id.typ', page(id)),
          },
          backlinksByTarget: const {},
        );
        Future<void> open(String id) async {
          home.workspace.replaceNote('notes/$id.typ', page(id));
          home.mode = 'normal';
          home.primaryDestination = 0;
          home.workspace.notifyListeners();
          await tester.pumpAndSettle();
        }

        for (final id in ids.reversed) {
          await open(id);
          await tester.tap(find.byKey(const Key('entity-details-toggle')));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('Porto'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('property-edit')), 'Faro');
        if (close) {
          await tester.tap(find.byKey(const Key('entity-details-toggle')));
          await tester.pumpAndSettle();
        } else {
          await open(ids.last);
          expect(find.byKey(const Key('property-edit')), findsNothing);
        }
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        await home.workspace.save(syncAfter: false);
        final [a, b] = [
          for (final id in ids) await storage.readText('notes/$id.typ'),
        ];
        expect(a, contains('"Faro"'));
        expect(b, page(ids.last));
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  String page(String id, String kind) =>
      '#import "/_system/anthorum.typ" as anthorum\n\n'
      '#show: anthorum.note.with(id: "$id", title: "Title $id", '
      'kind: "$kind", properties: ("city": "Porto"))\n\nHello\n';

  /// Opens `notes/[id].typ` with "Faro" typed in its city, or `example/two` in
  /// the GitHub address, and not confirmed.
  Future<(dynamic, MemoryVaultStorage)> typing(
    WidgetTester tester,
    String id, {
    bool github = false,
  }) async {
    final (home, storage) = await openJournal(tester, days: {0: 'A day.'});
    final path = 'notes/$id.typ';
    final text = page(id, github ? 'project' : 'person');
    await storage.writeText(path, text);
    home.workspace.index = VaultIndex(
      notesByPath: {path: scanNote(path, text)},
      backlinksByTarget: const {},
    );
    home.workspace.replaceNote(path, text);
    home.mode = 'normal';
    home.primaryDestination = 0;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entity-details-toggle')));
    await tester.pumpAndSettle();
    if (github) {
      await tester.enterText(
        find.widgetWithText(
          TextField,
          'GitHub address, for example name/project',
        ),
        'example/two',
      );
    } else {
      await tester.tap(find.text('Porto'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('property-edit')), 'Faro');
    }
    await tester.pump();
    return (home, storage);
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  for (final known in [true, false]) {
    testWidgets(
      known
          ? 'a detail typed in goes to the new path of a renamed page'
          : 'a detail typed in goes to a page renamed on another device',
      (tester) async {
        final id = 'renamed-$known', next = 'notes/new-$known.typ';
        final (home, storage) = await typing(tester, id);
        final text = page(id, 'person');
        await storage.writeText(next, text);
        await storage.delete('notes/$id.typ');
        if (known) {
          home.workspace.index = VaultIndex(
            notesByPath: {next: scanNote(next, text)},
            backlinksByTarget: const {},
          );
          home.workspace.replaceNote(next, text);
        } else {
          home.workspace.replaceNote('daily/2026/01/2026-01-01.typ', 'Old.');
        }
        home.workspace.notifyListeners();
        await settle(tester);
        await home.workspace.save(syncAfter: false);
        expect(await storage.readText(next), contains('"Faro"'));
        expect(await storage.exists('notes/$id.typ'), isFalse);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('a detail of a page deleted meanwhile is not lost in silence', (
    tester,
  ) async {
    final (home, storage) = await typing(tester, 'deleted-page');
    await storage.delete('notes/deleted-page.typ');
    home.workspace.replaceNote('daily/2026/01/2026-01-01.typ', 'Old.');
    home.workspace.notifyListeners();
    await settle(tester);
    expect(find.textContaining('it was deleted'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final github in [false, true]) {
    testWidgets(
      '${github ? 'a GitHub address' : 'a detail'} typed in never goes to '
      'another vault, and that is said',
      (tester) async {
        final id = 'vault-$github', path = 'notes/$id.typ';
        final (home, _) = await typing(tester, id, github: github);
        final text = page(id, github ? 'project' : 'person');
        final other = MemoryVaultStorage();
        await other.writeText(path, text);
        home.workspace.vault = Vault.withStorage(other);
        home.workspace.replaceNote('daily/2026/01/2026-01-01.typ', 'Old.');
        home.workspace.notifyListeners();
        await settle(tester);
        expect(await other.readText(path), text);
        expect(find.textContaining('the vault changed'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('a detail typed in is saved when the app goes out of view', (
    tester,
  ) async {
    final (home, storage) = await typing(tester, 'background');
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    // No frame comes in the background.
    await tester.idle();
    expect(await storage.readText('notes/background.typ'), contains('"Faro"'));
    expect(home.workspace.dirty, isFalse);
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a detail typed in is saved when the app quits', (tester) async {
    final (home, storage) = await typing(tester, 'quits');
    final before = ExitRequest.endWithin;
    ExitRequest.endWithin = (_) {};
    addTearDown(() => ExitRequest.endWithin = before);
    unawaited((home as WidgetsBindingObserver).didRequestAppExit());
    await settle(tester);
    expect(await storage.readText('notes/quits.typ'), contains('"Faro"'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('another table opens over the one on the screen', (tester) async {
    final (home, _) = await openJournal(tester, days: {0: 'Morning'});
    unawaited(home.openEntityKindTableForTesting('person') as Future<void>);
    await tester.pumpAndSettle();
    DatabaseScreen screen() =>
        tester.widget<DatabaseScreen>(find.byType(DatabaseScreen));
    expect(screen().kind, 'person');
    unawaited(home.openEntityKindTableForTesting('place') as Future<void>);
    await tester.pumpAndSettle();
    expect(screen().kind, 'place');
    await tester.pumpWidget(const SizedBox());
  });
}
