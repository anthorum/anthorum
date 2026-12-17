// frame: anthorum_home
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/anthorum_home_sheet.dart';
import 'package:anthorum/widgets/constants.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// The first-start sheet on a computer: where the one Anthorum folder goes
/// (docs/app-folders.md), against its frame.
void main() {
  testWidgets('a tap returns the choice, closing returns null', (tester) async {
    late BuildContext page;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            page = context;
            return const Scaffold();
          },
        ),
      ),
    );
    var picked = askAnthorumHome(page);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('anthorum-home-existing')));
    await tester.pumpAndSettle();
    expect(await picked, 'existing');
    picked = askAnthorumHome(page);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(await picked, isNull);
  });

  for (final brightness in Brightness.values) {
    testWidgets('anthorum_home ${brightness.name} frame', (tester) async {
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
      unawaited(askAnthorumHome(page));
      await tester.pumpAndSettle();
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/'
                      'anthorum_home_${brightness.name}.json',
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
}
