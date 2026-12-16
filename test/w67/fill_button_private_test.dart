import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/entity_header.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef note(String kind, [Map<String, Object?> properties = const {}]) =>
    NoteRef(
      id: 'n1',
      path: 'notes/n1.typ',
      title: 'Ana Silva',
      kind: kind,
      outgoingLinks: const [],
      properties: properties,
    );

// Fill info lives in the entity menu; the private hint is its subtitle
// there, not a row of its own under the title (EP.3).
Future<void> pump(WidgetTester tester, NoteRef n) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: EntityHeader(note: n, onOpenUrl: (_) {}, onFillInfo: () {}),
      ),
    ),
  );
  expect(find.text('Mark public to search the web'), findsNothing);
  await tester.tap(find.byKey(const Key('entity-more')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'a person without public: true shows the fill button and the private hint',
    (tester) async {
      await pump(tester, note('person'));
      expect(find.byKey(const Key('entity-fill-info')), findsOneWidget);
      expect(find.text('Mark public to search the web'), findsOneWidget);
    },
  );

  testWidgets(
    'a company without public: true shows the fill button and the private hint',
    (tester) async {
      await pump(tester, note('company'));
      expect(find.byKey(const Key('entity-fill-info')), findsOneWidget);
      expect(find.text('Mark public to search the web'), findsOneWidget);
    },
  );

  testWidgets('a person with public: true keeps Fill info', (tester) async {
    await pump(tester, note('person', {'public': true}));
    expect(find.byKey(const Key('entity-fill-info')), findsOneWidget);
    expect(find.text('Mark public to search the web'), findsNothing);
  });

  testWidgets('the flag also works as the string true', (tester) async {
    await pump(tester, note('person', {'public': 'true'}));
    expect(find.byKey(const Key('entity-fill-info')), findsOneWidget);
    expect(find.text('Mark public to search the web'), findsNothing);
  });

  testWidgets('a place keeps Fill info', (tester) async {
    await pump(tester, note('place'));
    expect(find.byKey(const Key('entity-fill-info')), findsOneWidget);
    expect(find.text('Mark public to search the web'), findsOneWidget);
  });
}
