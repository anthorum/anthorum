import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/virtual_plain_editor.dart';

void main() {
  testWidgets('builds visible rows and keeps undo working', (tester) async {
    final source = List.generate(220, (i) => 'paragraph $i').join('\n\n');
    var changed = source;
    final key = GlobalKey<VirtualPlainEditorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 600,
            child: VirtualPlainEditor(
              key: key,
              source: source,
              onChanged: (value) => changed = value,
            ),
          ),
        ),
      ),
    );

    expect(find.byType(TextField), findsAtLeastNWidgets(1));
    expect(find.byType(TextField).evaluate().length, lessThan(220));
    await tester.enterText(find.byType(TextField).first, 'edited');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 320));
    expect(changed, startsWith('edited'));
    key.currentState!.undo();
    await tester.pump();
    expect(changed, source);
  });

  testWidgets('coalesces rapid edits into one undo snapshot', (tester) async {
    var changed = 'one';
    final key = GlobalKey<VirtualPlainEditorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 200,
            child: VirtualPlainEditor(
              key: key,
              source: 'one',
              onChanged: (value) => changed = value,
            ),
          ),
        ),
      ),
    );
    final field = find.byType(TextField).first;
    await tester.enterText(field, 'two');
    await tester.enterText(field, 'three');
    key.currentState!.undo();
    await tester.pump();
    expect(changed, 'one');
  });

  testWidgets('a newer text keeps what was typed just before it', (
    tester,
  ) async {
    var changed = '';
    Widget page(String source) => MaterialApp(
      home: Scaffold(
        body: SizedBox(
          height: 200,
          child: VirtualPlainEditor(
            source: source,
            onChanged: (value) => changed = value,
          ),
        ),
      ),
    );
    await tester.pumpWidget(page('one\ntwo\nthree'));
    await tester.enterText(find.byType(TextField).first, 'one, typed');
    // Not handed over yet: the page still holds the old text.
    expect(changed, isEmpty);
    await tester.pumpWidget(page('one\ntwo\nthree, from the phone'));
    await tester.pumpWidget(page('one\ntwo\nthree, from the phone'));
    await tester.pump(const Duration(milliseconds: 1));
    expect(changed, 'one, typed\ntwo\nthree, from the phone');
    expect(find.text('one, typed'), findsOneWidget);
  });
}
