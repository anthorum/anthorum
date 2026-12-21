// frame: pick_link_target_sheet
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/ds/app_sheet.dart';
import 'package:anthorum/widgets/pick_link_target_sheet.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// Problems > a link that fits more than one page > Pick (graph format
/// GF.6): the notes the link may mean, against its FigCraft frame.
void main() {
  Future<Future<String?>> open(
    WidgetTester tester,
    Brightness brightness,
  ) async {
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
    final result = showAppSheet<String>(
      page,
      isScrollControlled: true,
      builder: (_) => const PickLinkTargetSheet(
        target: 'Lab',
        notePath: 'notes/2026-12-01 Notes.typ',
        candidates: [
          (id: 'lab', title: 'Lab', path: 'notes/Lab.typ'),
          (id: 'thesis-lab', title: 'Lab', path: 'projects/thesis/Lab.typ'),
        ],
      ),
    );
    await tester.pumpAndSettle();
    return result;
  }

  for (final brightness in Brightness.values) {
    testWidgets('pick_link_target_sheet ${brightness.name} frame', (
      tester,
    ) async {
      unawaited(await open(tester, brightness));
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/pick_link_target_sheet_${brightness.name}.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      final result = compareScreen(
        tester,
        frameDigest(spec),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
    });
  }

  testWidgets('a tap returns that note id', (tester) async {
    final result = await open(tester, Brightness.light);
    await tester.tap(find.text('projects/thesis/Lab.typ'));
    await tester.pumpAndSettle();
    expect(await result, 'thesis-lab');
  });
}
