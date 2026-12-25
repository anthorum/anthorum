import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum/widgets/family_life_lines.dart';

// A made-up family (no real people).
NoteRef _person(String id, String title, Map<String, Object?> properties) =>
    NoteRef(
      id: id,
      path: 'people/$id.typ',
      title: title,
      kind: 'person',
      outgoingLinks: const [],
      tags: const [],
      properties: properties,
    );

final _data = familyOf('nora', [
  _person('nora', 'Nora Reed', {
    'born': '1931',
    'died': '2009',
    'names': ['Nora Lind, born', 'Nora Reed, married 1962'],
    'partners': '[[paul]] married 1962',
  }),
  _person('paul', 'Paul Reed', {'born': '1930'}),
  _person('ada', 'Ada Reed', {'born': '1964', 'parents': '[[nora]], [[paul]]'}),
]);

void main() {
  Future<List<String>> pump(
    WidgetTester tester, {
    Size size = const Size(1000, 600),
    Set<String> faded = const {},
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tapped = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FamilyLifeLinesView(
            data: _data,
            faded: faded,
            onTap: (id, _) => tapped.add(id),
            today: DateTime(2026, 12, 24),
          ),
        ),
      ),
    );
    return tapped;
  }

  double opacity(WidgetTester tester, String key) => tester
      .widget<Opacity>(
        find
            .ancestor(
              of: find.byKey(ValueKey(key)),
              matching: find.byType(Opacity),
            )
            .first,
      )
      .opacity;

  testWidgets('a bar per person, split at the name change, with a ruler', (
    tester,
  ) async {
    await pump(tester);
    for (final id in ['nora', 'paul', 'ada']) {
      expect(find.byKey(ValueKey('life-bar-$id')), findsOneWidget);
    }
    expect(find.text('Nora Lind'), findsOneWidget);
    expect(find.byKey(const ValueKey('life-segment-nora-1')), findsOneWidget);
    expect(find.text('1950'), findsOneWidget);
    expect(find.byKey(const ValueKey('life-today')), findsOneWidget);
  });

  testWidgets('only guessed bars fade out', (tester) async {
    await pump(tester);
    expect(find.byKey(const ValueKey('life-guess-nora')), findsNothing);
    // Without a death year Ada is alive: her bar ends today, no guess.
    expect(find.byKey(const ValueKey('life-guess-ada')), findsNothing);
    // Paul would be 96.
    expect(find.byKey(const ValueKey('life-guess-paul')), findsOneWidget);
  });

  testWidgets('a tap on a name or a bar gives the person', (tester) async {
    final tapped = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('life-name-paul')));
    await tester.tap(find.byKey(const ValueKey('life-bar-ada')));
    expect(tapped, ['paul', 'ada']);
  });

  testWidgets('faded people are faded', (tester) async {
    await pump(tester, faded: {'paul'});
    expect(opacity(tester, 'life-bar-paul'), 0.3);
    expect(opacity(tester, 'life-name-paul'), 0.3);
    expect(opacity(tester, 'life-bar-ada'), 1);
  });

  testWidgets('zoom widens the bars', (tester) async {
    await pump(tester);
    final bar = find.byKey(const ValueKey('life-bar-nora'));
    final fit = tester.getSize(bar).width;
    await tester.tap(find.byKey(const ValueKey('life-zoom')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2×'));
    await tester.pumpAndSettle();
    expect(tester.getSize(bar).width, closeTo(fit * 2, 0.01));
  });

  testWidgets('a phone width does not overflow', (tester) async {
    await pump(tester, size: const Size(360, 640));
    expect(tester.takeException(), isNull);
  });
}
