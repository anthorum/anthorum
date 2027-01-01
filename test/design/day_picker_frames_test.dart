import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/day_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

void main() {
  late List<DateTime?> answers;

  Future<void> open(
    WidgetTester tester, {
    Brightness brightness = Brightness.light,
    Size size = const Size(360, 800),
    double textScale = 1,
  }) async {
    answers = [];
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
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
    unawaited(
      pickDay(
        page,
        initialDate: DateTime(2026, 3, 12, 15, 30),
        firstDate: DateTime(2000),
        lastDate: DateTime(2100),
      ).then(answers.add),
    );
    await tester.pumpAndSettle();
  }

  for (final brightness in Brightness.values) {
    testWidgets('day_picker ${brightness.name} frame', (tester) async {
      await open(tester, brightness: brightness);
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/day_picker_${brightness.name}.json',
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
      // Seven days share the whole width of the sheet, not of a small dialog.
      final step =
          tester.getCenter(find.text('20')).dx -
          tester.getCenter(find.text('19')).dx;
      expect(step, greaterThanOrEqualTo(kMinTapTarget));
    });
  }

  testWidgets('Choose gives the day without its time, Cancel gives none', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(answers, [DateTime(2026, 3, 12)]);

    await open(tester);
    await tester.tap(find.text('20'));
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(answers, [DateTime(2026, 3, 20)]);

    await open(tester);
    await tester.tap(find.text('20'));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(answers, [null]);
  });

  for (final (name, size, scale) in [
    ('large text', const Size(360, 640), 2.0),
    ('a phone on its side', const Size(800, 360), 1.0),
  ]) {
    testWidgets('with $name the buttons stay in reach', (tester) async {
      await open(tester, size: size, textScale: scale);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Choose'));
      await tester.pumpAndSettle();
      expect(answers, [DateTime(2026, 3, 12)]);
    });
  }
}
