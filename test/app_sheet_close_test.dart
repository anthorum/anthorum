import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/ds/app_sheet.dart';

/// Not everyone knows the swipe: a tap on the handle closes a dismissible sheet
/// (PT.9), and a desktop also has a Close button (D-CLOSE, 2026-12-17).
void main() {
  Future<void> open(WidgetTester tester, {bool dismissible = true}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAppSheet<void>(
              context,
              isDismissible: dismissible,
              builder: (_) =>
                  const AppSheet(title: 'Choose page', children: [Text('row')]),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('a desktop sheet closes with its Close button', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await open(tester);
    expect(find.byTooltip('Close'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Choose page'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a phone sheet has no X; a tap on its handle closes it', (
    tester,
  ) async {
    await open(tester);
    expect(find.byTooltip('Close'), findsNothing);
    final handle = find.byKey(const Key('sheet-handle'));
    expect(tester.getSize(handle), const Size.square(kMinTapTarget));
    expect(find.bySemanticsLabel('Close'), findsOneWidget);
    await tester.tap(handle);
    await tester.pumpAndSettle();
    expect(find.text('Choose page'), findsNothing);
  });

  testWidgets('a sheet that must be answered gets no Close', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await open(tester, dismissible: false);
    expect(find.byTooltip('Close'), findsNothing);
    expect(find.byKey(const Key('sheet-handle')), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });
}
