// More > Your year in the whole app: the notes of the open vault are counted.
import 'package:anthorum/entry_visibility.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/journal_vault.dart';
import '../support/main_places.dart';

void main() {
  testWidgets('More > Your year counts the open vault', (tester) async {
    entryDay = () => DateTime(2026, 12, 28);
    addTearDown(() => entryDay = DateTime.now);
    final now = DateTime.now();
    // In January the recap is about last year: take its last day.
    final ago = now.month == 1 ? now.day : 1;
    await openJournal(
      tester,
      size: const Size(400, 2400),
      theme: anthorumTheme(Brightness.light),
      days: {ago: 'Walk by the harbour.\n'},
    );
    await tester.tap(mainPlace('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Your year'));
    for (
      var i = 0;
      i < 20 && find.text('words written').evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('words written'), findsNWidgets(2));
    expect(find.text('4'), findsNWidgets(2));
    expect(find.text('Share this picture'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
