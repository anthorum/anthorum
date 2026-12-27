import 'package:anthorum_ui/ds/guarded.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('Copied is said only when the clipboard took it', (tester) async {
    var refuses = true;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => refuses && call.method == 'Clipboard.setData'
          ? throw PlatformException(code: 'busy')
          : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => copyText(context, 'abc', said: 'Code copied'),
              child: const Text('Copy'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(find.text('Code copied'), findsNothing);
    expect(find.byType(SnackBar), findsOneWidget);
    ScaffoldMessenger.of(tester.element(find.text('Copy'))).clearSnackBars();
    await tester.pumpAndSettle();
    refuses = false;
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(find.text('Code copied'), findsOneWidget);
  });
}
