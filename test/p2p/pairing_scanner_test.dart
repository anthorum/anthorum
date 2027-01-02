import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/every_page/devices.dart';

/// The scanner said "Paste the code instead" and had no field for it (PT.9).
void main() {
  testWidgets('without a camera the scanner leads to the code field', (
    tester,
  ) async {
    const camera = MethodChannel(
      'dev.steenbakker.mobile_scanner/scanner/method',
    );
    final messenger = tester.binding.defaultBinaryMessenger;
    // 2 is "denied".
    messenger.setMockMethodCallHandler(
      camera,
      (call) async => switch (call.method) {
        'state' => 2,
        'request' => false,
        _ => null,
      },
    );
    addTearDown(() => messenger.setMockMethodCallHandler(camera, null));
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => devicePages['DevicesPage']!(context),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Scan their code instead'));
    await tester.tap(find.text('Scan their code instead'));
    await tester.pumpAndSettle();
    expect(find.textContaining('permissionDenied'), findsNothing);
    await tester.tap(find.text('Type the code'));
    await tester.pumpAndSettle();
    expect(find.text('Code from the other device'), findsOneWidget);
  });
}
