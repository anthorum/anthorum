import 'dart:math' as math;

import 'package:anthorum_ui/ds/constants.dart';
import 'package:material_ui/material_ui.dart';

/// The column widths of a table in a page.
///
/// Weighted by the longest cell, but a column is never narrower than its
/// longest word, so a short word is not broken mid-word. When the longest
/// words of all columns cannot fit [available], the plain weights stay.
/// shortcut: the longest word is picked by character count and measured
/// once per column; a narrower glyph run that is longer in characters can win.
///
/// The last header gets [buttons] more room, unless the columns don't fit
/// then: the second value is false and the headers go under the buttons.
(Map<int, TableColumnWidth>, bool) inlineTableWidths(
  BuildContext context,
  List<List<({String text, bool bold})>> rows,
  double available,
  BorderSide border,
  double buttons,
) {
  final style = Theme.of(context).textTheme.bodyMedium;
  final scaler = MediaQuery.textScalerOf(context);
  final direction = Directionality.of(context);
  double widthOf(String word, bool bold) {
    final painter = TextPainter(
      text: TextSpan(
        text: word,
        style: bold ? style?.copyWith(fontWeight: FontWeight.w600) : style,
      ),
      textDirection: direction,
      textScaler: scaler,
    )..layout();
    final width = painter.width.ceilToDouble() + 2 * kSpace8 + border.width;
    painter.dispose();
    return width;
  }

  final weights = <double>[];
  final minimums = <double>[];
  for (final column in rows.first.asMap().keys) {
    var longest = 4;
    var word = '';
    var wordBold = false;
    for (final row in rows) {
      final (:text, :bold) = row[column];
      longest = math.max(longest, text.length);
      for (final part in text.split(RegExp(r'\s+'))) {
        if (part.length > word.length) {
          word = part;
          wordBold = bold;
        }
      }
    }
    weights.add(longest.clamp(4, 30).toDouble());
    minimums.add(widthOf(word, wordBold));
  }
  var beside = true;
  if (buttons > 0) {
    final (:text, :bold) = rows.first.last;
    final header = [
      for (final word in text.split(RegExp(r'\s+'))) widthOf(word, bold),
    ].reduce(math.max);
    final room = math.max(minimums.last, header + buttons);
    final others = minimums.fold(0.0, (a, b) => a + b) - minimums.last;
    beside = others + room <= available;
    if (beside) minimums.last = room;
  }
  final flex = {
    for (final (i, weight) in weights.indexed) i: FlexColumnWidth(weight),
  };
  if (!available.isFinite || minimums.fold(0.0, (a, b) => a + b) > available) {
    return (flex, beside);
  }
  // Give a column its minimum when its weighted share is smaller, then share
  // what is left among the others by weight; repeat until stable.
  final pinned = <int>{};
  var changed = true;
  while (changed) {
    changed = false;
    final left = available - pinned.fold(0.0, (sum, i) => sum + minimums[i]);
    final total = [
      for (final (i, w) in weights.indexed)
        if (!pinned.contains(i)) w,
    ].fold(0.0, (a, b) => a + b);
    for (final (i, w) in weights.indexed) {
      if (!pinned.contains(i) && left * w / total < minimums[i]) {
        pinned.add(i);
        changed = true;
      }
    }
  }
  if (pinned.isEmpty) return (flex, beside);
  return (
    {
      for (final i in flex.keys)
        i: pinned.contains(i) ? FixedColumnWidth(minimums[i]) : flex[i]!,
    },
    beside,
  );
}
