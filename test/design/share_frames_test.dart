import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/share_spaces.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/ds/app_sheet.dart';
import 'package:anthorum/widgets/share_sheets.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// The sharing sheets and dialogs (docs/sharing.md) against their FigCraft
/// frames, with made-up shares.
Map<String, Object?> _spec(String frame, Brightness brightness) =>
    (jsonDecode(
              File(
                'design/figcraft/specs/${frame}_${brightness.name}.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, Object?>();

void _expectFrame(WidgetTester tester, String frame, Brightness brightness) {
  final result = compareScreen(
    tester,
    frameDigest(_spec(frame, brightness)),
    brightness: brightness,
    unordered: const {'Cancel', 'Copy'},
  );
  expect(result.ok, isTrue, reason: result.toString());
}

Future<BuildContext> _blank(WidgetTester tester, Brightness brightness) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  late BuildContext page;
  await tester.pumpWidget(
    MaterialApp(
      theme: anthorumTheme(brightness),
      home: Builder(
        builder: (context) {
          page = context;
          return const Scaffold();
        },
      ),
    ),
  );
  return page;
}

SharePreview _preview() {
  final notes = [
    for (var i = 0; i < 42; i++)
      NoteRef(
        id: 'family-$i',
        path: 'notes/family-$i.typ',
        title: 'Person $i',
        outgoingLinks: const [],
      ),
  ];
  return SharePreview(
    SharePackage(
      zip: Uint8List(0),
      manifest: const {},
      plan: SharePlan(
        notes: notes,
        assetPaths: const ['assets/a.jpg', 'assets/b.jpg', 'assets/c.jpg'],
        boardPaths: const ['boards/family-me.board.json'],
        ontologyPaths: const [],
        missing: const [],
        limitedPeople: const [],
      ),
      cutLinks: const ['a -> x', 'b -> y'],
      droppedFields: const {'email': 3},
      droppedBoardCards: 0,
      warnings: const [],
    ),
  );
}

void main() {
  testWidgets('wrong passphrase error can wrap at large text sizes', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(body: OpenSharePassphraseDialog(wrong: true)),
        ),
      ),
    );
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.decoration!.errorMaxLines, greaterThan(1));
  });
  for (final brightness in Brightness.values) {
    testWidgets('shares_sheet ${brightness.name} frame', (tester) async {
      final page = await _blank(tester, brightness);
      unawaited(
        showAppSheet<void>(
          page,
          builder: (_) => SharesSheet(
            shares: [
              ShareRecord.fromJson({
                'schema': 1,
                'id': 'portuguese',
                'name': 'Portuguese class',
                'password': false,
                'version': 2,
              }),
            ],
            onOpen: (_) {},
            onNew: () {},
            onNewFamily: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      _expectFrame(tester, 'shares_sheet', brightness);
    });

    testWidgets('share_editor ${brightness.name} frame', (tester) async {
      final page = await _blank(tester, brightness);
      unawaited(
        showAppSheet<void>(
          page,
          isScrollControlled: true,
          builder: (_) => ShareEditorSheet(
            initial: ShareRecord.fromJson({
              'schema': 1,
              'id': 'family-tree',
              'name': 'Family tree',
              'from': 'Ana',
              'select': {
                'tags': ['family-tree'],
              },
            }),
            preview: (_) async => _preview(),
            canRemove: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      _expectFrame(tester, 'share_editor', brightness);
    });

    testWidgets('share_passphrase ${brightness.name} frame', (tester) async {
      final page = await _blank(tester, brightness);
      unawaited(
        showDialog<void>(
          context: page,
          builder: (_) => SharePassphraseDialog(
            name: 'Family tree',
            passphrase: 'kebu-trax-mipo-dwen-safy',
            onCopy: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      _expectFrame(tester, 'share_passphrase', brightness);
    });

    testWidgets('share_open_passphrase ${brightness.name} frame', (
      tester,
    ) async {
      final page = await _blank(tester, brightness);
      unawaited(
        showDialog<String>(
          context: page,
          builder: (_) => const OpenSharePassphraseDialog(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField),
        'kebu-trax-mipo-dwen-safy',
      );
      await tester.pump();
      _expectFrame(tester, 'share_open_passphrase', brightness);
    });

    testWidgets('shares_sheet_space ${brightness.name} frame', (tester) async {
      final page = await _blank(tester, brightness);
      unawaited(
        showAppSheet<void>(
          page,
          builder: (_) => SharesSheet(
            shares: const [],
            onOpen: (_) {},
            onNew: () {},
            space: const ShareSpaceRecord(
              id: 'family-tree',
              name: 'Family tree',
              owner: 'Ana',
              ownerId: '0123456789abcdef0123456789abcdef',
              version: 3,
              builtAt: '2026-12-15T10:00:00Z',
              files: {},
            ),
            liveSource: "Ana's PC",
            onLive: () {},
            onSendScreenshots: () {},
            sendNewScreenshots: true,
            onSendNewScreenshotsChanged: (on) async => on,
            reviewNotes: 2,
            onSendReview: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      _expectFrame(tester, 'shares_sheet_space', brightness);
    });

    testWidgets('share_invite ${brightness.name} frame', (tester) async {
      final page = await _blank(tester, brightness);
      unawaited(
        showDialog<void>(
          context: page,
          builder: (_) => ShareInviteDialog(
            name: 'Family tree',
            code: 'TYLOG1AEQ4XKZ7M2PDN5RW',
            onCopy: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      _expectFrame(tester, 'share_invite', brightness);
    });

    testWidgets('share_join ${brightness.name} frame', (tester) async {
      final page = await _blank(tester, brightness);
      unawaited(
        showDialog<String>(
          context: page,
          builder: (_) => const JoinShareDialog(owner: 'Ana'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'TYLOG1AEQ4XKZ7M2PDN5RW');
      await tester.pump();
      _expectFrame(tester, 'share_join', brightness);
    });
  }
}
