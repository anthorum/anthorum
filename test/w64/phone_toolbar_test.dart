import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

// frame: w64_whiteboard. Found on the P30 2026-12-05: "Add contained pages"
// pushed the More menu off a 360 dp screen (13 px of it visible).
void main() {
  late Directory dir;
  setUp(
    () async => dir = await Directory.systemTemp.createTemp('phone-toolbar'),
  );
  tearDown(() => deleteTempDir(dir));

  testWidgets(
    'phone toolbar keeps More on screen; contained pages live in More',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Whiteboard(
            board: const Board(
              id: 'lab',
              title: 'Lab Board',
              layout: 'free',
              scopeEntity: 'lab',
            ),
            storage: LocalVaultStorage(dir),
            index: null,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      final more = find.byTooltip('More');
      expect(more, findsOneWidget);
      final box = tester.getRect(more);
      expect(box.right, lessThanOrEqualTo(360));
      expect(box.width, greaterThanOrEqualTo(40));
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(find.text('Add contained pages'), findsOneWidget);
    },
  );
}
