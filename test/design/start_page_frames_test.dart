// frame: start_page, start_page_desktop, start_existing_sheet, start_error_reports
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/start_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

const _phone = Size(360, 800);
const _desktop = Size(1280, 800);

Future<BuildContext> _app(
  WidgetTester tester, {
  Size size = _phone,
  Brightness brightness = Brightness.light,
}) async {
  tester.view.physicalSize = size;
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

/// The first app start: one button for a new person, one for someone who
/// already has notes, against their frames.
void main() {
  testWidgets('one tap starts an empty journal', (tester) async {
    final picked = askStart(await _app(tester));
    await tester.pumpAndSettle();
    // A new person meets no question about vaults, folders or extensions.
    expect(
      find.textContaining(RegExp('vault', caseSensitive: false)),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('start-folder')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('start-fresh')));
    await tester.pumpAndSettle();
    expect(await picked, (way: StartWay.fresh, folder: null));
  });

  testWidgets('the sample is one tap away', (tester) async {
    final picked = askStart(await _app(tester));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('start-sample')));
    await tester.pumpAndSettle();
    expect((await picked)?.way, StartWay.sample);
  });

  testWidgets('existing notes: closing the sheet returns to the page', (
    tester,
  ) async {
    final picked = askStart(await _app(tester));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('start-existing')));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.byType(StartPage), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('start-existing')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('start-device')));
    await tester.pumpAndSettle();
    expect((await picked)?.way, StartWay.device);
  });

  testWidgets('an invitation is offered only where it can be opened', (
    tester,
  ) async {
    final picked = askStart(await _app(tester), canOpenInvitation: true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('I have pages or an invitation'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('I have an invitation'));
    await tester.pumpAndSettle();
    expect((await picked)?.way, StartWay.invitation);
  });

  testWidgets('a device without folder access does not offer one', (
    tester,
  ) async {
    unawaited(askStart(await _app(tester), canOpenFolder: false));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('start-existing')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('start-nextcloud')), findsOneWidget);
    expect(find.byKey(const ValueKey('start-folder')), findsNothing);
  });

  testWidgets('a computer can keep its notes in another folder', (
    tester,
  ) async {
    String? next = '/data/Anthorum';
    final picked = askStart(
      await _app(tester, size: _desktop),
      onChangeFolder: () async => next,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('start-folder')));
    await tester.pumpAndSettle();
    expect(find.text('Saved in /data/Anthorum'), findsOneWidget);
    // Closing the picker keeps the folder chosen before.
    next = null;
    await tester.tap(find.byKey(const ValueKey('start-folder')));
    await tester.pumpAndSettle();
    expect(find.text('Saved in /data/Anthorum'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('start-fresh')));
    await tester.pumpAndSettle();
    expect(await picked, (way: StartWay.fresh, folder: '/data/Anthorum'));
  });

  testWidgets('Back does not reveal the empty app behind the page', (
    tester,
  ) async {
    unawaited(askStart(await _app(tester)));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(StartPage), findsOneWidget);
  });

  testWidgets('error reports: both answers count, equally large', (
    tester,
  ) async {
    for (final agreed in [true, false]) {
      final answer = askErrorReports(await _app(tester));
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byKey(const ValueKey('error-reports-true'))),
        tester.getSize(find.byKey(const ValueKey('error-reports-false'))),
      );
      await tester.ensureVisible(
        find.byKey(ValueKey('error-reports-$agreed')),
      );
      await tester.tap(find.byKey(ValueKey('error-reports-$agreed')));
      await tester.pumpAndSettle();
      expect(await answer, agreed);
    }
  });

  testWidgets('large text on a small phone scrolls and overflows nowhere', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    unawaited(askStart(await _app(tester, size: const Size(320, 480))));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const ValueKey('start-existing')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('start-existing')));
    await tester.pumpAndSettle();
    expect(find.byType(StartExistingSheet), findsOneWidget);
  });

  for (final brightness in Brightness.values) {
    for (final frame in const [
      'start_page',
      'start_page_desktop',
      'start_existing_sheet',
      'start_error_reports',
    ]) {
      testWidgets('$frame ${brightness.name} frame', (tester) async {
        final page = await _app(
          tester,
          size: frame.endsWith('desktop') ? _desktop : _phone,
          brightness: brightness,
        );
        unawaited(switch (frame) {
          'start_page_desktop' => askStart(
            page,
            onChangeFolder: () async => null,
            canOpenInvitation: true,
          ),
          'start_error_reports' => askErrorReports(page),
          _ => askStart(page, canOpenInvitation: true),
        });
        await tester.pumpAndSettle();
        if (frame == 'start_existing_sheet') {
          await tester.tap(find.byKey(const ValueKey('start-existing')));
          await tester.pumpAndSettle();
        }
        final spec =
            (jsonDecode(
                      File(
                        'design/figcraft/specs/'
                        '${frame}_${brightness.name}.json',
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
}
