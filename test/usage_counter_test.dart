import 'dart:io';

import 'package:anthorum/usage_counter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory dir;
  late File file;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('usage');
    file = File('${dir.path}/usage.json');
  });
  tearDown(() => dir.deleteSync(recursive: true));
  final year = DateTime.now().year;

  test('letters count, deletions and pastes do not', () async {
    final counter = UsageCounter(file: file)
      ..typed(10, 11)
      ..typed(11, 16)
      ..typed(16, 3)
      ..typed(3, 900);
    expect((await counter.of(year)).letters, 6);
    // A second run of the app adds to the same file.
    final again = UsageCounter(file: file)..typed(0, 1);
    expect((await again.of(year)).letters, 7);
    expect((await again.of(year - 1)).letters, 0);
    expect(dir.listSync(), hasLength(1));
  });

  test('typing does not write the file for every key', () async {
    final counter = UsageCounter(file: file);
    for (var i = 0; i < 499; i++) {
      counter.typed(i, i + 1);
    }
    await pumpEventQueue();
    expect(file.existsSync(), isFalse);
  });

  test('a damaged file starts again', () async {
    file.writeAsStringSync('{"20');
    final counter = UsageCounter(file: file)..typed(0, 2);
    expect((await counter.of(year)).letters, 2);
  });

  testWidgets('the way scrolled counts both ways, a jump does not', (
    tester,
  ) async {
    final counter = UsageCounter(file: file);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) =>
            NotificationListener<ScrollUpdateNotification>(
              onNotification: counter.scrolled,
              child: child!,
            ),
        home: ListView(
          controller: scroll,
          children: [for (var i = 0; i < 200; i++) SizedBox(height: 50)],
        ),
      ),
    );
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pump();
    final down = scroll.offset;
    await tester.drag(find.byType(ListView), const Offset(0, 100));
    await tester.pump();
    final up = down - scroll.offset;
    scroll.jumpTo(5000);
    await tester.pumpAndSettle();
    final usage = await tester.runAsync(() => counter.of(year));
    expect(down, greaterThan(200));
    expect(
      usage!.metres,
      // The file keeps centimetres.
      closeTo((down + up) * UsageCounter.metresPerPixel, 0.006),
    );
  });
}
