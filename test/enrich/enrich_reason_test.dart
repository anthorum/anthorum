import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/enrich_review.dart';
import 'package:anthorum_core/anthorum_core.dart';

Future<void> pumpRow(
  WidgetTester tester, {
  required String surface,
  required NoteRef target,
}) async {
  final decision = EnrichDecision(
    EnrichMention(surface: surface, type: 'topic', line: 1),
    EnrichStatus.review,
    [EnrichCandidate(target, 1, strong: false)],
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListView(
          children: [
            EnrichReview(
              source: 'new $surface today',
              decisions: [decision],
              pages: [target],
              onAccept: (_, _) {},
              onReject: (_, _) {},
              onCreate: (_) {},
              onIgnore: (_) {},
            ),
          ],
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('an alias match says which alias', (tester) async {
    const target = NoteRef(
      id: 'a1',
      path: 'a1.typ',
      title: 'ABFS Deep Dive Guide',
      kind: 'note',
      aliases: ['ABFS'],
      outgoingLinks: [],
    );
    await pumpRow(tester, surface: 'ABFS', target: target);
    final reason = find.byKey(const ValueKey('enrich-reason-1-ABFS'));
    expect(reason, findsOneWidget);
    expect(tester.widget<Text>(reason).data, 'Matches alias ABFS');
  });

  testWidgets('a word of the title says so', (tester) async {
    const target = NoteRef(
      id: 'a2',
      path: 'a2.typ',
      title: 'Why boards matter',
      kind: 'note',
      outgoingLinks: [],
    );
    await pumpRow(tester, surface: 'boards', target: target);
    final reason = find.byKey(const ValueKey('enrich-reason-1-boards'));
    expect(reason, findsOneWidget);
    expect(tester.widget<Text>(reason).data, 'Same word as in the title');
  });

  testWidgets('the whole title needs no reason', (tester) async {
    const target = NoteRef(
      id: 'a3',
      path: 'a3.typ',
      title: 'Blender',
      kind: 'note',
      outgoingLinks: [],
    );
    await pumpRow(tester, surface: 'Blender', target: target);
    expect(find.byKey(const ValueKey('enrich-row-1-Blender')), findsOneWidget);
    expect(find.byKey(const ValueKey('enrich-reason-1-Blender')), findsNothing);
  });
}
