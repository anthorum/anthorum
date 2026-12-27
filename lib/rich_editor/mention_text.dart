/// The text around a page or tag that a person picks from the list.
library;

import 'package:flutter/services.dart';

/// Whether [now] still has between [start] and [caret] what [then] had. A sync
/// or the person can change the text while the picked page is made.
bool samePlace(String then, String now, int start, int caret) =>
    start <= caret &&
    caret <= then.length &&
    caret <= now.length &&
    then.substring(start, caret) == now.substring(start, caret);

/// [value] with a space after the chip before the caret, where none is: the
/// next # or @ needs one.
TextEditingValue spaceAfterChip(TextEditingValue value) {
  final at = value.selection.extentOffset;
  final text = value.text;
  if (!value.selection.isCollapsed || at < 0 || at > text.length) return value;
  // A newline still needs the space: only a real space or tab already there.
  if (at < text.length && ' \t.,;:!?)]'.contains(text[at])) return value;
  return value.copyWith(
    text: text.replaceRange(at, at, ' '),
    selection: TextSelection.collapsed(offset: at + 1),
    composing: TextRange.empty,
  );
}
