import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart' show VaultIndex, scanNote;
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:material_ui/material_ui.dart';

import '../support/journal_vault.dart' hide MemoryVaultStorage;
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
