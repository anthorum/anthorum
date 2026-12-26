import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/open_page.dart';

/// About 300 printed pages, with links and formulas: their widgets are new on
/// every build, which must not lay the whole text out again.
final _longPage = [
  for (var i = 0; i < 3500; i++) ...[
    if (i % 25 == 0) '== Part $i',
    'Words on line $i that are long enough to wrap, ${'and more ' * 20}'
        '${i % 5 == 0 ? r'with $x^2$ and #link("https://example.org")[a link]' : ''}.',
    '',
  ],
].join('\n');

void main() {
  testWidgets('sharing a long page does not lay its text out again', (
    tester,
  ) async {
    String? shared;
    final dynamic home = await openPage(
      tester,
      title: 'Long',
      source: _longPage,
      onSharePdf: (name, Uint8List _) async => shared = name,
    );
    RenderEditable longest() => tester.allRenderObjects
        .whereType<RenderEditable>()
        .reduce((a, b) => a.plainText.length > b.plainText.length ? a : b);
    final before = longest();
    final text = before.text;
    expect(before.plainText.length, greaterThan(600000));
    var hasWidgets = false;
    text!.visitChildren((span) {
      if (span is PlaceholderSpan) hasWidgets = true;
      return !hasWidgets;
    });
    expect(hasWidgets, isTrue);

    // A redraw of the screen and a menu that takes the focus change no text.
    final focus = tester
        .stateList(find.byType(EditableText))
        .cast<EditableTextState>()
        .firstWhere((field) => field.renderEditable == before)
        .widget
        .focusNode;
    focus.requestFocus();
    await tester.pumpAndSettle();
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    focus.unfocus();
    await tester.pumpAndSettle();
    expect(identical(longest().text, text), isTrue, reason: 'redraw');

    final sharing = home.sharePdfForTesting() as Future<void>;
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      // The field keeps its text object as long as nothing has to be laid out.
      expect(identical(longest().text, text), isTrue, reason: 'frame $i');
    }
    await sharing;
    expect(shared, 'Long');
    await tester.pumpAndSettle();
  });
}
