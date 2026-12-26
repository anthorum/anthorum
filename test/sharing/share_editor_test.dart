import 'dart:async';
import 'dart:typed_data';

import 'package:anthorum/share_spaces.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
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
    List<({String id, String name})> devices = const [],
    Future<void> Function(String id)? onRemoveDevice,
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
            devices: devices,
            onRemoveDevice: onRemoveDevice,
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
    expect(find.text('2 pages'), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, 'diary');
    await tester.pump();
    expect((canSend(tester), canInvite(tester)), (false, false));
    expect(find.text('2 pages'), findsNothing);
    // Nothing leaves by Save when no device follows the share.
    expect(canSave(tester), isTrue);

    await tester.pump(const Duration(seconds: 1));
    expect(asked.last.$1.select.tags, ['diary']);
    asked.last.$2.complete(_preview(7));
    await tester.pump();
    expect(find.text('7 pages'), findsOneWidget);
    expect((canSend(tester), canInvite(tester)), (true, true));
  });

  testWidgets('a switch turns Send off until its preview is there', (
    tester,
  ) async {
    final asked = await open(tester, devices: [(id: 'a', name: 'Pixel 8')]);
    await tester.tap(find.text('Living people in full'));
    await tester.pump();
    expect(canSend(tester), isFalse);
    // Save reaches the devices on live updates.
    expect(canSave(tester), isFalse);
    asked.last.$2.complete(_preview(2));
    await tester.pump();
    expect((canSend(tester), canSave(tester)), (true, true));
  });

  testWidgets('one device can be taken off a share', (tester) async {
    final removed = <String>[];
    await open(
      tester,
      devices: [(id: 'a', name: 'Pixel 8'), (id: 'b', name: 'Moto')],
      onRemoveDevice: (id) async => removed.add(id),
    );
    await tester.ensureVisible(find.text('Pixel 8'));
    await tester.tap(find.text('Pixel 8'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(removed, isEmpty);
    await tester.tap(find.text('Pixel 8'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(removed, ['a']);
    expect(find.text('Pixel 8'), findsNothing);
    expect(find.text('Moto'), findsOneWidget);
    expect(find.textContaining('1 device'), findsOneWidget);
  });

  testWidgets('Send file sends only the list that was shown', (tester) async {
    final asked = <Completer<SharePreview>>[];
    ShareEditResult? sent;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => sent = await showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              builder: (_) => ShareEditorSheet(
                initial: newShareRecord(name: 'Class', tags: const ['class']),
                preview: (_) {
                  asked.add(Completer<SharePreview>());
                  return asked.last.future;
                },
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    Future<void> answer(int notes) async {
      asked.last.complete(_preview(notes));
      await tester.pump();
    }

    const changed = 'The list has changed. Check it, then send.';
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await answer(2);

    await tester.tap(find.text('Send file'));
    await tester.pump();
    expect(asked, hasLength(2));
    expect(canSend(tester), isFalse);
    await answer(3);
    await tester.pump(const Duration(seconds: 1));
    expect(sent, isNull);
    expect(find.text('3 pages'), findsOneWidget);
    expect(find.text(changed), findsOneWidget);

    await tester.tap(find.text('Send file'));
    await tester.pump();
    await answer(3);
    await tester.pump(const Duration(seconds: 1));
    expect(sent?.action, ShareEditAction.send);
    expect(asked, hasLength(3));
  });
}
