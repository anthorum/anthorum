// The Details of a page (SIM.13): only what it has, each with a copy button.
import 'package:anthorum/widgets/entity_header.dart';
import 'package:anthorum_core/models.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _ana = NoteRef(
  id: 'ana-details',
  path: 'notes/ana-details.typ',
  title: 'Ana Example',
  kind: 'person',
  aliases: ['Annie'],
  properties: {
    'email': 'ana@example.org',
    'birthday': '1990-02-01',
    'nickname': ['Nanny', 'Nan'],
  },
  outgoingLinks: [],
);

void main() {
  var added = 0;
  final opened = <String>[];

  Future<void> pump(WidgetTester tester) async {
    added = 0;
    opened.clear();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: EntityHeader(
              note: _ana,
              onOpenUrl: opened.add,
              onEditDetails: () => added++,
              pickRelation:
                  (_, _, _, {anchor, rowPath, allowCreate = true}) async =>
                      null,
            ),
          ),
        ),
      ),
    );
    // Open or closed is remembered per page for the session.
    if (find.text('Hide details').evaluate().isEmpty) {
      await tester.tap(find.byKey(const Key('entity-details-toggle')));
      await tester.pump();
    }
  }

  testWidgets('an empty field has no row; one row adds a detail', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('+ add'), findsNothing);
    await tester.tap(find.text('+ Add detail'));
    expect(added, 1);
  });

  testWidgets('own names, several values and dates show', (tester) async {
    await pump(tester);
    expect(find.text('Nickname'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Nan')).dy,
      greaterThan(tester.getTopLeft(find.text('Nanny')).dy),
    );
    expect(find.text('1 Feb 1990'), findsOneWidget);
    // The mail row has a button more; its value begins where the others do.
    expect(
      tester.getTopLeft(find.text('ana@example.org')).dx,
      tester.getTopLeft(find.text('1 Feb 1990')).dx,
    );
  });

  testWidgets('copy writes the row, one value a line', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await pump(tester);
    await tester.tap(find.byKey(const Key('property-copy-nickname')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('property-copy-birthday')));
    await tester.pump();
    expect(copied, ['Nanny\nNan', '1 Feb 1990']);
    expect(find.text('Copied'), findsOneWidget);
  });

  testWidgets('an address still opens', (tester) async {
    await pump(tester);
    await tester.tap(find.text('ana@example.org'));
    expect(opened, ['mailto:ana@example.org']);
  });

  test('the line under the title has the other names', () {
    expect(entitySubtitle(_ana), 'Person · also Annie');
  });
}
