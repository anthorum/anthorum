import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/ds/app_sheet.dart';
import 'package:anthorum/widgets/link_part_sheet.dart';
import 'package:anthorum_core/scanner.dart' show PagePart, Passage;

void main() {
  Future<(PagePart?,)?> pick(WidgetTester tester, String choice) async {
    late Future<(PagePart?,)?> result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => result = showAppSheet<(PagePart?,)>(
              context,
              builder: (_) => const LinkPartSheet(
                title: 'Baddeley 2000',
                parts: [
                  PagePart.heading('My thoughts', 1),
                  PagePart.heading('Memory models', 2),
                  PagePart.passage(
                    Passage(id: 'b-p4-a3f', page: 4, quote: 'the buffer'),
                  ),
                ],
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Whole page'), findsOneWidget);
    expect(find.text('Memory models'), findsOneWidget);
    expect(find.text('p. 4: “the buffer”'), findsOneWidget);
    await tester.tap(find.text(choice));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('the part sheet returns the chosen section or passage', (
    tester,
  ) async {
    expect((await pick(tester, 'Memory models'))!.$1!.heading, 'Memory models');
    expect(
      (await pick(tester, 'p. 4: “the buffer”'))!.$1!.passage!.id,
      'b-p4-a3f',
    );
    final whole = await pick(tester, 'Whole page');
    expect(whole, isNotNull);
    expect(whole!.$1, isNull);
  });
}
