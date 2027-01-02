import 'package:anthorum/widgets/graph_connections_sheet.dart';
import 'package:anthorum_ui/atlas.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/graph.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/connections_box.dart';
import '../support/material_fonts.dart';

void main() {
  final index = connectionsBox();
  setUpAll(loadMaterialFonts);

  Future<List<String?>> open(WidgetTester tester, String id) async {
    final answers = <String?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => answers.add(
                await showAppSheet<String>(
                  context,
                  isScrollControlled: true,
                  builder: (_) => GraphConnectionsSheet(
                    index: index,
                    page: index.notesByPath['notes/$id.typ']!,
                    now: DateTime(2026, 12, 24),
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return answers;
  }

  Future<void> choose(WidgetTester tester, String title) async {
    await tester.tap(find.byKey(const Key('connect-to')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(title).last);
    await tester.pumpAndSettle();
  }

  testWidgets('lists close pages with why, open tasks and last change', (
    tester,
  ) async {
    final answers = await open(tester, 'plan');
    expect(find.text('Boat'), findsNothing, reason: 'linked already');
    expect(
      find.text('In common: Boat · 2 open tasks · changed 12 Dec'),
      findsOne,
    );
    expect(
      find.text('In common: #trip · 1 open task · changed 3 Dec'),
      findsOne,
    );
    await tester.tap(find.text('Harbour'));
    await tester.pumpAndSettle();
    expect(answers, ['notes/harbour.typ']);
  });

  testWidgets('shows the way to a chosen page, step by step', (tester) async {
    await open(tester, 'packing');
    await choose(tester, 'Harbour');
    expect(find.text('4 steps to Harbour'), findsOne);
    final order = [
      for (final text in const [
        'has the tag', '#trip', 'also on', 'Trip plan', //
        'Boat', 'Harbour',
      ])
        tester.getTopLeft(find.text(text)).dy,
    ];
    expect(order, [...order]..sort());
    expect(find.text('links to'), findsNWidgets(2));
    expect(find.text('Close, but not linked yet'), findsNothing);

    await choose(tester, 'Soup');
    expect(find.text('No way between these two pages.'), findsOne);
  });

  testWidgets('a direct link', (tester) async {
    await open(tester, 'boat');
    await choose(tester, 'Trip plan');
    expect(find.text('Linked directly'), findsOne);
    expect(find.text('linked from'), findsOne);
  });

  testWidgets('a page alone says so', (tester) async {
    await open(tester, 'recipe');
    expect(
      find.text('No unlinked page shares a link or a tag with this one.'),
      findsOne,
    );
  });

  testWidgets('the button is there for a chosen page, not for a tag', (
    tester,
  ) async {
    final asked = <String>[];
    Future<void> show(String selected) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GraphView(
            key: ValueKey(selected),
            graph: buildNoteGraph(index),
            currentPath: null,
            atlas: const AtlasState(map: 'allFiles'),
            initialSelectedPath: selected,
            onOpenPath: (_) {},
            onConnections: asked.add,
          ),
        ),
      ),
    );
    await show('notes/plan.typ');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('How it connects'));
    expect(asked, ['notes/plan.typ']);
    await show('concept:trip');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('graph-open')), findsOne);
    expect(find.byKey(const Key('graph-connections')), findsNothing);
  });

  testWidgets('a suggested link leaves its answers whole on a phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GraphView(
            graph: const NoteGraph(
              nodes: [
                GraphNode(path: 'a', title: 'Trip plan'),
                GraphNode(path: 'b', title: 'Harbour'),
              ],
              edges: [
                GraphEdge(from: 'a', to: 'b', status: KnowledgeStatus.proposed),
              ],
            ),
            currentPath: 'a',
            initialSelectedPath: 'b',
            onOpenPath: (_) {},
            onAcceptSuggestion: (_, _) async {},
            onRejectSuggestion: (_, _) async {},
            onConnections: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('graph-connections')), findsNothing);
    expect(
      tester.getRect(find.byKey(const Key('graph-open'))).right,
      lessThanOrEqualTo(360),
    );
    expect(tester.getSize(find.text('Harbour')).width, greaterThan(0));
  });
}
