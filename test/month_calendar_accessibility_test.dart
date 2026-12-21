import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/month_calendar.dart';
import 'package:anthorum/widgets/constants.dart';

void main() {
  testWidgets('calendar days keep minimum tap targets at large text size', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
          child: Scaffold(
            body: MonthCalendar(
              initialMonth: DateTime(2026, 12),
              dayMarks: (daily: <String>{}, refs: <String>{}),
              onOpenDay: (_) {},
            ),
          ),
        ),
      ),
    );
    final size = tester.getSize(
      find.byKey(const Key('calendar-day-2026-12-01')),
    );
    expect(size.width, greaterThanOrEqualTo(kMinTapTarget));
    expect(size.height, greaterThanOrEqualTo(kMinTapTarget));
  });
}
