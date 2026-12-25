import 'dart:async';
import 'dart:typed_data';

import 'package:anthorum/share_spaces.dart';
import 'package:anthorum/widgets/ds/app_tile.dart';
import 'package:anthorum/widgets/share_sheets.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

SharePreview _preview(int notes) => SharePreview(
  SharePackage(
    zip: Uint8List(0),
    manifest: const {},
    plan: SharePlan(
      notes: [
        for (var i = 0; i < notes; i++)
          NoteRef(
            id: 'n$i',
            path: 'notes/n$i.typ',
            title: 'Note $i',
            outgoingLinks: const [],
          ),
      ],
      assetPaths: const [],
      boardPaths: const [],
      ontologyPaths: const [],
      missing: const [],
      limitedPeople: const [],
    ),
    cutLinks: const [],
    droppedFields: const {},
    droppedBoardCards: 0,
    warnings: const [],
  ),
);

void main() {
  bool canSend(WidgetTester tester) =>
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed != null;
  bool canInvite(WidgetTester tester) => tester
      .widget<AppTile>(find.widgetWithText(AppTile, 'Live updates'))
      .enabled;
  bool canSave(WidgetTester tester) =>
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Save'))
          .onPressed !=
      null;

  Future<List<(ShareRecord, Completer<SharePreview>)>> open(
    WidgetTester tester, {
    int liveDevices = 0,
  }) async {
    final asked = <(ShareRecord, Completer<SharePreview>)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ShareEditorSheet(
            initial: ShareRecord.fromJson({
              'schema': 1,
              'id': 'class',
              'name': 'Class',
              'select': {
                'tags': ['class'],
              },
            }),
            liveDevices: liveDevices,
            preview: (record) {
              final answer = Completer<SharePreview>();
              asked.add((record, answer));
              return answer.future;
            },
          ),
        ),
      ),
    );
    asked.single.$2.complete(_preview(2));
    await tester.pump();
    return asked;
  }

  testWidgets('a preview that fails says so and can be tried again', (
    tester,
  ) async {
    final asked = await open(tester);
    await tester.enterText(find.byType(TextField).last, 'diary');
    await tester.pump(const Duration(milliseconds: 500));
    asked.last.$2.completeError(const FormatException('bad board'));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('Could not work out what leaves.'), findsOneWidget);
    expect(canSend(tester), isFalse);

    await tester.ensureVisible(find.text('Try again'));
    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    asked.last.$2.complete(_preview(1));
    await tester.pump();
    expect(canSend(tester), isTrue);
  });

  testWidgets('Send waits until the preview shows the typed tags', (
    tester,
  ) async {
    final asked = await open(tester);
    expect((canSend(tester), canInvite(tester)), (true, true));
    expect(find.text('2 notes'), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, 'diary');
    await tester.pump();
    expect((canSend(tester), canInvite(tester)), (false, false));
    expect(find.text('2 notes'), findsNothing);
    // Nothing leaves by Save when no device follows the share.
    expect(canSave(tester), isTrue);

    await tester.pump(const Duration(seconds: 1));
    expect(asked.last.$1.select.tags, ['diary']);
    asked.last.$2.complete(_preview(7));
    await tester.pump();
    expect(find.text('7 notes'), findsOneWidget);
    expect((canSend(tester), canInvite(tester)), (true, true));
  });

  testWidgets('a switch turns Send off until its preview is there', (
    tester,
  ) async {
    final asked = await open(tester, liveDevices: 1);
    await tester.tap(find.text('Living people in full'));
    await tester.pump();
    expect(canSend(tester), isFalse);
    // Save reaches the devices on live updates.
    expect(canSave(tester), isFalse);
    asked.last.$2.complete(_preview(2));
    await tester.pump();
    expect((canSend(tester), canSave(tester)), (true, true));
  });
}
