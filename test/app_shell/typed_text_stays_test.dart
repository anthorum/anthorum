import 'dart:async';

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
