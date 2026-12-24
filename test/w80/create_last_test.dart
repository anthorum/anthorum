import 'package:anthorum/editor_autocomplete.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/widgets/note_picker_sheet.dart';
import 'package:anthorum/widgets/share_from_sheet.dart';
import 'package:anthorum_core/models.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _sam = NoteRef(
  id: 'sam-reed',
  path: 'notes/sam-reed.typ',
  title: 'Sam Reed',
  kind: 'person',
  outgoingLinks: [],
);

const _match = MentionSuggestion(id: 'sam-reed', title: 'Sam Reed');

MentionSuggestion _create(String typed, String kind) => MentionSuggestion(
  id: typed,
  title: typed,
  noteKind: kind,
  subtitle: 'Create $kind',
  create: true,
);

void main() {
  test('link menu rows: existing matches first, creating last', () {
    final rows = orderMentionSuggestions([
      _create('Sam', 'person'),
      _match,
      _create('Sam', 'note'),
    ]);
    expect(rows.map((r) => r.create), [false, true, true]);
    expect(rows[1].noteKind, 'person');
  });

  for (final trigger in ['@', '[[']) {
    testWidgets(
      '$trigger: Enter takes a match that arrives after create rows',
      (tester) async {
        final chosen = <MentionSuggestion>[];
        final controller = AnthorumEditingController(
          source: '',
          onSourceChanged: (_) {},
          onError: (e) => fail('$e'),
          onProtectedTap: (_) {},
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AnthorumRichEditor(
                controller: controller,
                onInsert: () async {},
                onMentionQuery: (query, _) async => [
                  if (query == 'Sam') _match,
                  _create(query, 'person'),
                  _create(query, 'note'),
                ],
                onSelectMention: (item) async => chosen.add(item),
              ),
            ),
          ),
        );
        final field = find.byKey(const Key('rich-journal-editor'));
        await tester.tap(field);
        for (final typed in ['Sa', 'Sam']) {
          await tester.enterText(field, '$trigger$typed');
          await tester.pump(const Duration(milliseconds: 200));
          await tester.pump();
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(chosen.map((c) => c.title), ['Sam Reed']);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  Future<Object? Function()> openSheet(
    WidgetTester tester,
    Widget sheet,
  ) async {
    Object? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async =>
                  result = await showModalBottomSheet<Object>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => sheet,
                  ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return () => result;
  }

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
  }

  Future<void> enter(WidgetTester tester) async {
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  for (final label in ['New person or place', 'Create person']) {
    testWidgets('picker: "$label" stands below the existing page', (
      tester,
    ) async {
      await openSheet(
        tester,
        NotePickerSheet(notes: const [_sam], createLabel: label),
      );
      await search(tester, 'Sam');
      expect(
        tester.getTopLeft(find.text('Sam Reed')).dy,
        lessThan(tester.getTopLeft(find.text(label)).dy),
      );
    });
  }

  testWidgets('picker: the create row is in view under a long list', (
    tester,
  ) async {
    await openSheet(
      tester,
      NotePickerSheet(
        notes: List.filled(60, _sam),
        createLabel: 'New person or place',
      ),
    );
    expect(find.text('New person or place').hitTestable(), findsOneWidget);
  });

  testWidgets('picker: Enter takes the first existing match', (tester) async {
    final result = await openSheet(
      tester,
      NotePickerSheet(
        notes: const [_sam],
        createLabel: 'New person or place',
        createLabelFor: (t) => "Create '$t'",
      ),
    );
    await search(tester, 'Sam');
    await enter(tester);
    expect(result(), same(_sam));
  });

  testWidgets('share sheet: Enter takes the first existing match', (
    tester,
  ) async {
    final result = await openSheet(
      tester,
      const ShareFromSheet(notes: [_sam], recent: []),
    );
    await search(tester, 'Sam');
    await enter(tester);
    expect(result(), same(_sam));
  });
}
