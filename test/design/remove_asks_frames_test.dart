// frames: server_delete_dialog, page_delete_dialog,
// share_remove_dialog, share_device_remove_dialog, library_delete_dialog, thing_delete_dialog, quit_unsaved_dialog,
// recording_discard_dialog, row_edits_discard_dialog,
// project_put_back_dialog
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:anthorum_ui/ds/remove_asks.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// The asks before a removal that can't be undone (packages/anthorum_ui/lib/ds/remove_asks.dart)
/// and before a new vault takes the place of one that did not open, against
/// their FigCraft frames. The device ask is checked in
/// sync_overview_frames_test.dart beside its sheet.
void main() {
  testWidgets('pages that stay may have a box of their own', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    unawaited(
      confirmDeleteThing(
        tester.element(find.byType(Scaffold)),
        'Trip to the coast',
        place: 'My notes',
        pages: 8,
        pictures: 0,
        stay: 2,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        '2 pages stay: they also belong somewhere else or have their own box.',
      ),
      findsOneWidget,
    );
  });

  final asks = <String, Future<bool> Function(BuildContext)>{
    'server_delete_dialog': confirmDeleteServer,
    'quit_unsaved_dialog': confirmQuitUnsaved,
    'recording_discard_dialog': confirmDiscardRecording,
    'row_edits_discard_dialog': confirmDiscardRowEdits,
    'page_delete_dialog': (c) =>
        confirmDeletePage(c, 'Ada Lovelace', linking: 3, keptDays: 30),
    'thing_delete_dialog': (c) => confirmDeleteThing(
      c,
      'Trip to the coast',
      place: 'My notes',
      pages: 8,
      pictures: 3,
      linking: 1,
    ),
    'project_put_back_dialog': (c) => confirmPutProjectBack(
      c,
      'Garden shed',
      vault: 'Garden shed',
      place: 'My notes',
    ),
    'library_delete_dialog': (c) => confirmDeleteLibraryItem(
      c,
      'Rain on the Tagus',
      screenshot: false,
      keptDays: 30,
    ),
    'vault_not_opened_dialog': (c) => confirmNewVault(
      c,
      name: 'Thesis',
      path: '/home/ada/Thesis',
      reason: 'This box marker is malformed or unsupported.',
    ),
    'share_remove_dialog': (c) =>
        confirmRemoveShare(c, 'Family tree', liveDevices: 2),
    'share_device_remove_dialog': (c) => confirmRemoveShareDevice(c, 'Pixel 8'),
  };
  for (final MapEntry(key: frame, value: ask) in asks.entries) {
    for (final brightness in Brightness.values) {
      testWidgets('$frame ${brightness.name} frame', (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: anthorumTheme(brightness),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => ask(context),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        final spec =
            (jsonDecode(
                      File(
                        'design/figcraft/specs/${frame}_${brightness.name}.json',
                      ).readAsStringSync(),
                    )
                    as Map)
                .cast<String, Object?>();
        final result = compareScreen(
          tester,
          frameDigest(spec),
          brightness: brightness,
          unordered: const {'Cancel', 'Keep editing'},
        );
        expect(result.ok, isTrue, reason: result.toString());
      });
    }
  }
}
