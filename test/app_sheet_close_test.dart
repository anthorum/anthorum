import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/ds/app_sheet.dart';

/// Desktop tester D-CLOSE (2026-12-17): a mouse user cannot drag a sheet
/// down, so on a desktop a dismissible sheet has a Close button.
void main() {
  Future<void> open(WidgetTester tester, {bool dismissible = true}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAppSheet<void>(
              context,
              isDismissible: dismissible,
              builder: (_) => const AppSheet(
                title: 'Choose note',
                children: [Text('row')],
              ),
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
    expect(find.text('Choose note'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a phone sheet keeps only its drag handle', (tester) async {
    await open(tester);
    expect(find.text('Choose note'), findsOneWidget);
    expect(find.byTooltip('Close'), findsNothing);
  });

  testWidgets('a sheet that must be answered gets no Close', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await open(tester, dismissible: false);
    expect(find.byTooltip('Close'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });
}
