import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Read-mode links are text spans inside the paragraph, not widgets: these
/// find a link [label] by its glyph boxes.
RenderParagraph readParagraphWith(WidgetTester tester, String label) =>
    tester.renderObject<RenderParagraph>(
      find
          .byWidgetPredicate(
            (w) => w is RichText && w.text.toPlainText().contains(label),
          )
          .last,
    );

/// The global rectangle of the first line of [label] in its paragraph.
Rect readLinkRect(WidgetTester tester, String label) {
  final paragraph = readParagraphWith(tester, label);
  final start = paragraph.text.toPlainText().indexOf(label);
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: start, extentOffset: start + label.length),
  );
  expect(boxes, isNotEmpty, reason: 'no boxes for "$label"');
  return boxes.first.toRect().shift(paragraph.localToGlobal(Offset.zero));
}

/// The [TextSpan] that carries [label].
TextSpan readLinkSpan(WidgetTester tester, String label) {
  TextSpan? found;
  readParagraphWith(tester, label).text.visitChildren((span) {
    if (span is TextSpan && span.text == label) {
      found = span;
      return false;
    }
    return true;
  });
  expect(found, isNotNull, reason: 'no span "$label"');
  return found!;
}

Future<void> tapReadLink(WidgetTester tester, String label) =>
    tester.tapAt(readLinkRect(tester, label).center);
