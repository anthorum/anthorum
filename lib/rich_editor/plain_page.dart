part of '../rich_editor.dart';

/// Whether [document] holds nothing but plain paragraphs.
bool _onlyPlainText(AnthorumDocument document) => document.blocks.every(
  (block) =>
      block.style == AnthorumBlockStyle.paragraph &&
      block.parts.length == 1 &&
      !block.parts.single.isAtom,
);

extension AnthorumPlainPage on AnthorumEditingController {
  /// Takes the whole [text] of a page that is edited line by line
  /// (`VirtualPlainEditor`). It is not typing, so no rule for Enter, a list, a
  /// task or a link applies: the page then shows exactly this text.
  void takePlainText(String text) {
    if (text == this.text) return;
    if (_syntaxErrorLine != null ||
        document.blocks.isEmpty ||
        text.contains(_object) ||
        !_onlyPlainText(document)) {
      value = editedValue(this.text, text);
      return;
    }
    _clearComposition();
    final before = _snapshot();
    final change = _replacement(this.text, text);
    document._replacePlain(change);
    _commitEdit(
      before,
      caret: change.start + change.replacement.length,
      source: document.toSource(validate: false),
    );
  }
}

extension on AnthorumDocument {
  /// Builds the paragraphs that [change] touches again from their text. Of
  /// more than two line ends in a row the last two part the paragraphs.
  void _replacePlain(_Replacement change) {
    final ranges = _ranges;
    var first = ranges.lastIndexWhere((range) => range.start <= change.start);
    if (first < 0) first = 0;
    var last = ranges.indexWhere((range) => range.end >= change.oldEnd, first);
    if (last < 0) last = blocks.length - 1;
    final start = ranges[first].start;
    final head = blocks[first];
    final tail = blocks[last];
    final pieces = visibleText
        .substring(start, ranges[last].end)
        .replaceRange(
          change.start - start,
          change.oldEnd - start,
          change.replacement,
        )
        .split(RegExp(r'\n\n(?!\n)'));
    final style = head.parts.single.style.seen == tail.parts.single.style.seen
        ? head.parts.single.style.seen
        : const AnthorumInlineStyle();
    final id = DateTime.now().microsecondsSinceEpoch;
    blocks.replaceRange(first, last + 1, [
      for (final (i, piece) in pieces.indexed)
        if (i == 0 && piece == head.visibleText)
          head..separator = pieces.length == 1 ? tail.separator : '\n\n'
        else if (i > 0 &&
            i == pieces.length - 1 &&
            piece == tail.visibleText &&
            tail != head)
          tail
        else
          _newParagraph(
            piece,
            id + i,
            separator: i == pieces.length - 1 ? tail.separator : '\n\n',
          )..parts = [AnthorumInline.text(piece, style: style)],
    ]);
    _uniqueIds();
  }
}
