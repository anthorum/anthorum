import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/cell_editor.dart';

const _source = '#strong[Lead] engineer';
const _field = Key('rich-cell-field');

Future<({List<String> calls, Future<bool> result})> _open(
  WidgetTester tester, {
  required Future<String?> Function(String text) submit,
}) async {
  final calls = <String>[];
  late Future<bool> result;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () {
              result = editRichCell(
                context,
                source: _source,
                submit: (text) {
                  calls.add(text);
                  return submit(text);
                },
              );
            },
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return (calls: calls, result: result);
}

void main() {
  testWidgets('shows the dialog for the code of a cell', (tester) async {
    await _open(tester, submit: (_) async => null);
    await tester.pumpAndSettle();
    expect(find.text('Edit as code'), findsOneWidget);
    expect(find.byKey(_field), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(_field)).controller!.text,
      _source,
    );
    expect(find.text('Saved exactly as you type it.'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);
  });

  testWidgets('the source field is monospace and multiline', (tester) async {
    await _open(tester, submit: (_) async => null);
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byKey(_field));
    expect(field.style?.fontFamily, 'monospace');
    expect(field.maxLines == null || field.maxLines! > 1, isTrue);
  });

  testWidgets('Save submits unchanged and edited source exactly', (
    tester,
  ) async {
    final opened = await _open(tester, submit: (_) async => null);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(opened.calls, [_source]);
    expect(await opened.result, isTrue);

    final next = await _open(tester, submit: (_) async => null);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(_field), '#strong[Lead] engineers');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(next.calls, ['#strong[Lead] engineers']);
    expect(find.text('Edit as code'), findsNothing);
    expect(await next.result, isTrue);
  });

  testWidgets('a refusal stays open with the typed text for correction', (
    tester,
  ) async {
    var attempts = 0;
    final opened = await _open(
      tester,
      submit: (_) async => ++attempts == 1
          ? 'The text has an unclosed bracket, parenthesis, brace or quote.'
          : null,
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(_field), '#strong[Lead] engineers');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'The text has an unclosed bracket, parenthesis, brace or quote.',
      ),
      findsOneWidget,
    );
    expect(
      tester.widget<TextField>(find.byKey(_field)).controller!.text,
      '#strong[Lead] engineers',
    );

    await tester.enterText(find.byKey(_field), '#strong[Lead engineers]');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(opened.calls, [
      '#strong[Lead] engineers',
      '#strong[Lead engineers]',
    ]);
    expect(find.text('Edit as code'), findsNothing);
    expect(await opened.result, isTrue);
  });

  testWidgets('Cancel closes without submitting and returns false', (
    tester,
  ) async {
    final opened = await _open(tester, submit: (_) async => null);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(opened.calls, isEmpty);
    expect(await opened.result, isFalse);
  });

  testWidgets('Save is disabled while submit is pending', (tester) async {
    final pending = Completer<String?>();
    final opened = await _open(tester, submit: (_) => pending.future);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    // The primary action is a FilledButton (design guard, frame W58.F3).
    final save = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Save'),
    );
    expect(save.onPressed, isNull);
    await tester.tap(find.text('Save'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(opened.calls, [_source]);
    pending.complete(null);
    await tester.pumpAndSettle();
    expect(await opened.result, isTrue);
  });
}
