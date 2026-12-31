/// The text around a page or tag that a person picks from the list, and what a
/// link chip shows.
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

/// A pasted URL usually arrives as its own label, so the chip ends up holding
/// the whole address — 827 of them in this vault, the longest 258 characters.
/// The chip is deliberately unbounded (a hand-authored `#step[...]` body must
/// stay readable), so a raw URL wrapped into a multi-line slab 70% of the
/// viewport wide, mid-sentence. Show what identifies the link instead: host,
/// plus a trimmed path when there is room.
String shortenUrlLabel(String label) {
  if (label.length <= 48) return label;
  final uri = Uri.tryParse(label);
  if (uri == null || !uri.hasAuthority) return label;
  final host = uri.host.replaceFirst(RegExp(r'^www\.'), '');
  final path = uri.path.replaceFirst(RegExp(r'/$'), '');
  if (path.isEmpty || path.replaceAll('/', '').isEmpty) return host;
  final tail = path.split('/').where((s) => s.isNotEmpty).last;
  return tail.length > 32 ? '$host/${tail.substring(0, 31)}…' : '$host/$tail';
}
