// frames: settings_folder_lock, anthorum_password_set, anthorum_password_unlock,
// anthorum_password_remove
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/anthorum_password_dialog.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/settings/folder_lock_page.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// Lock and backup (docs/app-folders.md → Passwords) and its password
/// dialogs against their FigCraft frames.
void _expectFrame(WidgetTester tester, String frame, Brightness brightness) {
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
    unordered: const {'Cancel'},
  );
  expect(result.ok, isTrue, reason: result.toString());
}

Future<BuildContext> _pump(
  WidgetTester tester,
  Brightness brightness, [
  Widget? home,
]) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  late BuildContext page;
  await tester.pumpWidget(
    MaterialApp(
      theme: anthorumTheme(brightness),
      home:
          home ??
          Builder(
            builder: (context) {
              page = context;
              return const Scaffold();
            },
          ),
    ),
  );
  await tester.pumpAndSettle();
  return home == null ? page : tester.element(find.byWidget(home));
}

Future<void> _dialog(
  WidgetTester tester,
  Brightness brightness,
  AnthorumPasswordDialog dialog,
) async {
  final page = await _pump(tester, brightness);
  unawaited(showDialog<String>(context: page, builder: (_) => dialog));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a new password must be typed the same twice', (tester) async {
    final page = await _pump(tester, Brightness.light);
    final result = showDialog<String>(
      context: page,
      builder: (_) => setAnthorumPasswordDialog(),
    );
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'one');
    await tester.enterText(fields.at(1), 'two');
    await tester.tap(find.text('Set'));
    await tester.pumpAndSettle();
    expect(find.text('The two passwords differ'), findsOneWidget);
    await tester.enterText(fields.at(1), 'one');
    await tester.tap(find.text('Set'));
    await tester.pumpAndSettle();
    expect(await result, 'one');
  });

  testWidgets('a missing password is named', (tester) async {
    await _dialog(tester, Brightness.light, setAnthorumPasswordDialog());
    await tester.tap(find.text('Set'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a password'), findsOneWidget);
  });

  testWidgets('large text and an open keyboard leave every field reachable', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final page = await _pump(tester, Brightness.light);
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    unawaited(
      showDialog<String>(
        context: page,
        builder: (_) => setAnthorumPasswordDialog(),
      ),
    );
    await tester.pumpAndSettle();
    final again = find.byType(TextField).at(1);
    await tester.ensureVisible(again);
    await tester.pumpAndSettle();
    expect(
      tester.getRect(again).bottom,
      lessThanOrEqualTo(tester.getRect(find.byType(FilledButton)).top),
    );
    await tester.tap(again);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(again).focusNode ??
          FocusManager.instance.primaryFocus,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('changing returns the current and the new password', (
    tester,
  ) async {
    final page = await _pump(tester, Brightness.light);
    final result = showDialog<String>(
      context: page,
      builder: (_) => const AnthorumPasswordDialog(
        title: 'Change',
        message: 'm',
        action: 'Change',
        repeat: true,
        current: true,
      ),
    );
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'old');
    await tester.enterText(fields.at(1), 'new');
    await tester.enterText(fields.at(2), 'new');
    await tester.tap(find.text('Change').last);
    await tester.pumpAndSettle();
    expect(await result, 'old\u0000new');
  });

  for (final brightness in Brightness.values) {
    testWidgets('settings_folder_lock ${brightness.name} frame', (
      tester,
    ) async {
      await _pump(tester, brightness, const FolderLockPage());
      _expectFrame(tester, 'settings_folder_lock', brightness);
    });

    testWidgets('anthorum_password_set ${brightness.name} frame', (
      tester,
    ) async {
      await _dialog(tester, brightness, setAnthorumPasswordDialog());
      _expectFrame(tester, 'anthorum_password_set', brightness);
    });

    testWidgets('anthorum_password_remove ${brightness.name} frame', (
      tester,
    ) async {
      await _dialog(tester, brightness, removeAnthorumPasswordDialog());
      _expectFrame(tester, 'anthorum_password_remove', brightness);
    });

    testWidgets('anthorum_password_unlock ${brightness.name} frame', (
      tester,
    ) async {
      await _dialog(tester, brightness, unlockAnthorumDialog());
      _expectFrame(tester, 'anthorum_password_unlock', brightness);
    });
  }
}
