// frame: add_to_note_sheet
// frame: add_to_note_popover
// frame: short_choice_popover
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/widgets/add_to_note_sheet.dart';
import 'package:anthorum/widgets/ds/ds.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// "Add to note" on a phone and next to its button on a large window, and a
/// short choice next to the pressed ⋮ (owner 2026-12-23: the menu filled the
/// whole Mac window and most of it was empty).
void main() {
  setUp(PopoverAnchor.install);
  final columns = {
    'H1',
    ...kMagicActionGroups.keys,
    for (final (_, label) in kMagicActionDisplay.values) label,
  };

  Map<String, Object?> spec(String name, Brightness brightness) =>
      (jsonDecode(
                File(
                  'design/figcraft/specs/${name}_${brightness.name}.json',
                ).readAsStringSync(),
              )
              as Map)
          .cast();

  /// A page with one button at [at]; pressing it calls [open].
  Future<void> press(
    WidgetTester tester,
    Size window,
    Alignment at,
    Future<Object?> Function(BuildContext context) open, {
    Brightness brightness = Brightness.light,
  }) async {
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(brightness),
        home: Scaffold(
          body: Align(
            alignment: at,
            child: Builder(
              builder: (context) => IconButton(
                tooltip: 'Open',
                icon: const Icon(AppIcons.overflow),
                onPressed: () => unawaited(open(context)),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Open'));
    await tester.pumpAndSettle();
  }

  MagicAction? picked;
  Future<Object?> addToNote(BuildContext context) async =>
      picked = await showAppSheet<MagicAction>(
        context,
        isScrollControlled: true,
        popover: true,
        popoverWidth: kAddToNoteWidth,
        builder: (_) => const AddToNoteSheet(),
      );

  Future<Object?> exportAs(BuildContext context) => showAppSheet<String>(
    context,
    builder: (sheet) => AppSheet(
      title: 'Export as',
      children: [
        for (final format in ['Markdown', 'PDF'])
          ListTile(
            title: Text(format),
            onTap: () => Navigator.pop(sheet, format),
          ),
      ],
    ),
  );

  Rect surface(WidgetTester tester) => tester.getRect(find.byType(AppSheet));

  for (final brightness in Brightness.values) {
    for (final (name, window, at, open) in [
      (
        'add_to_note_sheet',
        const Size(360, 800),
        Alignment.bottomLeft,
        addToNote,
      ),
      (
        'add_to_note_popover',
        const Size(1280, 800),
        Alignment.bottomLeft,
        addToNote,
      ),
      (
        'short_choice_popover',
        const Size(1280, 800),
        Alignment.topRight,
        exportAs,
      ),
    ]) {
      testWidgets('$name ${brightness.name} frame', (tester) async {
        await press(tester, window, at, open, brightness: brightness);
        final result = compareScreen(
          tester,
          frameDigest(spec(name, brightness)),
          brightness: brightness,
          // The page behind the popover is only a backdrop.
          knownDrift: const {'Chapter', 'Theatre'},
          // Drawn column by column, read row by row.
          unordered: name == 'add_to_note_sheet' ? const {'H1'} : columns,
        );
        expect(result.ok, isTrue, reason: result.toString());
      });
    }
  }

  for (final window in const [
    Size(360, 800),
    Size(390, 844),
    Size(1440, 900),
  ]) {
    testWidgets('every choice is in sight at ${window.width}', (tester) async {
      await press(tester, window, Alignment.bottomLeft, addToNote);
      for (final action in kMagicActionGroups.values.expand((a) => a)) {
        if (action == MagicAction.draft) continue;
        final rect = tester.getRect(find.text(kMagicActionDisplay[action]!.$2));
        expect(rect.bottom, lessThanOrEqualTo(window.height));
        expect(rect.top, greaterThanOrEqualTo(0));
      }
      final scroll = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(AppSheet),
              matching: find.byWidgetPredicate(
                (w) => w is Scrollable && w.axis == Axis.vertical,
              ),
            )
            .first,
      );
      expect(scroll.position.maxScrollExtent, 0);
    });
  }

  testWidgets('typing finds a choice and Enter takes it', (tester) async {
    await press(tester, const Size(1440, 900), Alignment.bottomLeft, addToNote);
    await tester.enterText(find.byType(TextField), 'quo');
    await tester.pump();
    expect(find.text('Nothing with that name'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'tab');
    await tester.pump();
    expect(find.text('Note link'), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(picked, MagicAction.table);
  });

  testWidgets('a short choice opens at its button, Escape closes it', (
    tester,
  ) async {
    await press(tester, const Size(1440, 900), Alignment.topRight, exportAs);
    final button = tester.getRect(find.byTooltip('Open'));
    final popover = surface(tester);
    expect(popover.width, kPopoverWidth);
    expect(popover.top - button.bottom, lessThan(kSpace24));
    expect(popover.right, greaterThan(button.left - kSpace24));
    expect(find.byType(BottomSheet), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Export as'), findsNothing);
  });

  testWidgets('on a phone it stays a bottom sheet', (tester) async {
    await press(tester, const Size(390, 844), Alignment.topRight, exportAs);
    expect(find.byType(BottomSheet), findsOneWidget);
  });

  testWidgets('a tall sheet is at most 640 wide', (tester) async {
    await press(
      tester,
      const Size(1440, 900),
      Alignment.topRight,
      (context) => showAppSheet<void>(
        context,
        isScrollControlled: true,
        builder: (_) => const AppSheet(title: 'Long', children: []),
      ),
    );
    expect(surface(tester).width, kSheetMaxWidth);
    expect(surface(tester).center.dx, 720);
  });
}
