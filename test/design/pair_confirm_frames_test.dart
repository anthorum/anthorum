// frame: pair_confirm_sheet
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/ds/app_sheet.dart';
import 'package:anthorum/widgets/settings/pair_confirm_sheet.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// Settings > Devices > Add device, after a code is scanned or typed: the step that names both vaults before
/// pairing them, against its FigCraft frame.
void main() {
  Future<Future<bool?>> open(
    WidgetTester tester,
    Brightness brightness, {
    int myNotes = 840,
    String myVault = 'Thesis',
  }) async {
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
    final result = showAppSheet<bool>(
      page,
      isScrollControlled: true,
      builder: (_) => PairConfirmSheet(
        theirVault: 'Family tree',
        theirNotes: 120,
        myVault: myVault,
        myNotes: myNotes,
      ),
    );
    await tester.pumpAndSettle();
    return result;
  }

  for (final brightness in Brightness.values) {
    testWidgets('pair_confirm_sheet ${brightness.name} frame', (tester) async {
      unawaited(await open(tester, brightness));
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/pair_confirm_sheet_${brightness.name}.json',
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

  testWidgets('an empty vault here gets no warning; Pair returns true', (
    tester,
  ) async {
    final result = await open(tester, Brightness.light, myNotes: 0);
    expect(find.byKey(const ValueKey('pair-mix-warning')), findsNothing);
    expect(find.textContaining('is empty'), findsOneWidget);
    await tester.tap(find.text('Pair Thesis'));
    await tester.pumpAndSettle();
    expect(await result, isTrue);
  });

  testWidgets('the same vault name gets no warning; Cancel returns false', (
    tester,
  ) async {
    final result = await open(tester, Brightness.light, myVault: 'Family tree');
    expect(find.byKey(const ValueKey('pair-mix-warning')), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await result, isFalse);
  });
}
