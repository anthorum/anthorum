import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/reading_mode.dart';

void main() {
  testWidgets('the rating sheet offers Junk and still returns shit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    String? rating;
    await tester.pumpWidget(
      MaterialApp(
        home: ReadingMode(
          source: 'First paragraph.\n\nSecond paragraph.',
          path: null,
          fontScale: 1,
          nightMode: false,
          onExit: () {},
          onPreferencesChanged: (_, _) async {},
          onProgress: (_, _) async {},
          canRate: true,
          onRate: (value) async => rating = value,
        ),
      ),
    );
    final scroll = find.byKey(const Key('reading-scroll'));
    await tester.fling(scroll, const Offset(0, -5000), 5000);
    await tester.pumpAndSettle();
    Future<void> pull() async {
      final g = await tester.startGesture(tester.getCenter(scroll));
      for (var i = 0; i < 10; i++) {
        await g.moveBy(const Offset(0, -20));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await tester.pump();
    }

    await pull();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 600)),
    );
    await pull();
    await tester.pumpAndSettle();

    expect(find.text('Rate this article'), findsOneWidget);
    expect(find.byKey(const Key('rate-shit')), findsOneWidget);
    expect(find.text('Junk'), findsOneWidget);
    expect(
      find.text('Delete and never fetch this source again'),
      findsOneWidget,
    );
    expect(find.text('Delete article'), findsNothing);

    await tester.tap(find.byKey(const Key('rate-shit')));
    await tester.pumpAndSettle();
    expect(rating, 'shit');
  });
}
