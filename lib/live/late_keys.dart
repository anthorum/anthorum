// Feature: p2p_live
import 'dart:math';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' hide LiveText;
import 'package:flutter/widgets.dart' show TextEditingController;

/// Keeps every letter when the text of a field changes while someone types.
///
/// The system's keyboard has its own copy of the text. After the app changes
/// the text (another person typed on this page), a key pressed before the new
/// text reached the keyboard still arrives with the older text around it. Taken
/// as it is, that takes the other person's letters away. This finds the text
/// the key was pressed on and makes the same edit in the present text.
class LateKeys extends TextInputFormatter {
  LateKeys(this._field, {DateTime Function() now = DateTime.now})
    : _clock = now,
      _held = [_Held(_field.value)] {
    _field.addListener(_changed);
  }

  static final _all = Expando<LateKeys>();

  /// The one of [field], which lives as long as the field does.
  static LateKeys of(TextEditingController field) =>
      _all[field] ??= LateKeys(field);

  /// Longer than a new text takes to reach the keyboard.
  static const window = Duration(seconds: 2);

  final TextEditingController _field;
  final DateTime Function() _clock;

  /// The texts the keyboard may hold, oldest first; the last one is the text
  /// of the field.
  List<_Held> _held;
  DateTime? _putAt;

  @visibleForTesting
  int get heldTexts => _held.length;

  /// Call it just before the field takes what another person typed. Without
  /// that the keyboard's text is taken as it is.
  void othersTyped() {
    _changed();
    _putAt = _clock();
  }

  /// The field got a text that did not come from the keyboard.
  void _changed() {
    _forgetOld();
    if (_putAt == null) {
      _held = [_Held(_field.value)];
      return;
    }
    final now = _field.text;
    if (now == _held.last.text) {
      _held.last.caret = _field.selection.extentOffset;
      return;
    }
    final edit = _Edit.between(_held.last.text, now);
    for (final held in _held) {
      held.since.add(edit);
    }
    final at = _putAt = _clock();
    _held.add(_Held(_field.value)..at = at);
  }

  void _forgetOld() {
    final at = _putAt;
    if (at == null) return;
    final now = _clock();
    if (now.difference(at) > window) {
      _held = [_held.last];
      _putAt = null;
      return;
    }
    // A text is old once the next one had the time to reach the keyboard: else
    // steady typing of another person keeps them all.
    final next = _held.skip(1).takeWhile((h) => now.difference(h.at) > window);
    _held.removeRange(0, next.length);
  }

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    _changed();
    if (_putAt == null) return newValue;
    // The keyboard ends its word on an older text: no letter was taken away.
    final ended = oldValue.composing.isValid
        ? _held.lastIndexWhere(
            (held) =>
                held.text == newValue.text &&
                held.caret == newValue.selection.extentOffset,
            _held.length - 2,
          )
        : -1;
    final base = ended >= 0
        ? ended
        : _held.length == 1 || _madeHere(oldValue, newValue)
        ? _held.length - 1
        : _pressedOn(newValue);
    if (base == _held.length - 1) {
      _held = [_Held(newValue)];
      return newValue;
    }
    final present = _held.last.text;
    var mine = _Edit.between(
      _held[base].text,
      newValue.text,
      caret: newValue.selection.extentOffset,
    );
    final since = <_Edit>[];
    for (final step in _held[base].since) {
      since.add(step.after(mine, first: true));
      mine = mine.after(step, first: false);
    }
    final text = mine.applied(present);
    if (since.fold(newValue.text, (text, step) => step.applied(text)) != text) {
      since
        ..clear()
        ..add(_Edit.between(newValue.text, text));
    }
    int moved(int offset) =>
        since.fold(offset, (offset, step) => step.moved(offset));
    final selection = newValue.selection;
    final composing = newValue.composing;
    final value = TextEditingValue(
      text: text,
      selection: selection.isValid
          ? selection.copyWith(
              baseOffset: moved(selection.baseOffset),
              extentOffset: moved(selection.extentOffset),
            )
          : selection,
      composing: composing.isValid
          ? TextRange(start: moved(composing.start), end: moved(composing.end))
          : composing,
    );
    // The keyboard holds what it sent, or one of the texts still on their way.
    _held = [_Held(newValue, since), ..._held.skip(base + 1)];
    for (final held in _held.skip(1)) {
      held.since.add(mine);
    }
    if (text != newValue.text) _held.add(_Held(value));
    // The keyboard just sent from an older text: the others can still come.
    final at = _putAt = _clock();
    for (final held in _held) {
      held.at = at;
    }
    return value;
  }

  /// Whether [now] is one plain edit at the caret or the selection of [old]:
  /// then the key was pressed on the present text.
  static bool _madeHere(TextEditingValue old, TextEditingValue now) {
    final at = old.selection;
    if (!at.isValid) return false;
    final caret = now.selection.extentOffset;
    final more = now.text.length - old.text.length;
    final typed = more + at.end - at.start;
    if (typed >= 0 &&
        caret == at.start + typed &&
        old.text.replaceRange(
              at.start,
              at.end,
              now.text.substring(at.start, caret),
            ) ==
            now.text) {
      return true;
    }
    if (!at.isCollapsed || more >= 0) return false;
    return (caret == at.start || caret == at.start + more) &&
        old.text.replaceRange(caret, caret - more, '') == now.text;
  }

  /// The text of [_held] that needs the smallest edit to become [now]. A key
  /// leaves the caret behind what it typed.
  int _pressedOn(TextEditingValue now) {
    final caret = now.selection.extentOffset;
    int cost(int i) {
      final held = _held[i];
      // No key leaves all as it was: it was pressed on another text.
      if (held.text == now.text) return held.caret == caret ? 3 : 0;
      final edit = _Edit.between(held.text, now.text, caret: caret);
      // Letters are typed more often than taken away.
      final sure = edit._putEnd == caret && edit.put.isNotEmpty;
      return edit.size * 2 + (sure ? 0 : 1);
    }

    var best = _held.length - 1;
    var least = cost(best);
    for (var i = best - 1; i >= 0; i--) {
      final size = cost(i);
      if (size < least) (best, least) = (i, size);
    }
    return best;
  }
}

class _Held {
  _Held(TextEditingValue value, [List<_Edit>? since])
    : text = value.text,
      caret = value.selection.extentOffset,
      since = since ?? [];

  final String text;
  int caret;

  /// When the field got it; set for every text that has one before it.
  late DateTime at;

  /// What turned [text] into the text of the field.
  final List<_Edit> since;
}

/// The text from [start] to [end] became [put].
class _Edit {
  const _Edit(this.start, this.end, this.put);

  /// Where the same letter stands twice, [caret] tells which one was typed.
  factory _Edit.between(String old, String now, {int caret = -1}) {
    final more = now.length - old.length;
    if (more > 0 && caret >= more && caret <= now.length) {
      final at = caret - more;
      final put = now.substring(at, caret);
      if (old.replaceRange(at, at, put) == now) return _Edit(at, at, put);
    }
    final shortest = min(old.length, now.length);
    var start = 0;
    while (start < shortest && old.codeUnitAt(start) == now.codeUnitAt(start)) {
      start++;
    }
    var same = 0;
    while (same < shortest - start &&
        old.codeUnitAt(old.length - 1 - same) ==
            now.codeUnitAt(now.length - 1 - same)) {
      same++;
    }
    return _Edit(
      start,
      old.length - same,
      now.substring(start, now.length - same),
    );
  }

  final int start;
  final int end;
  final String put;

  int get size => end - start + put.length;
  int get _more => put.length - (end - start);
  int get _putEnd => start + put.length;

  String applied(String text) => text.replaceRange(start, end, put);

  /// Where the place [offset] is after this edit; behind what was put there.
  int moved(int offset) {
    if (offset < start) return offset;
    return offset >= end ? offset + _more : _putEnd;
  }

  /// This edit in the text that [other] changed. Where both put something at
  /// one place, the one that is [first] stands before the other.
  _Edit after(_Edit other, {required bool first}) {
    final from = first && start <= other.start ? start : other.moved(start);
    final to = start == end
        ? from
        : end <= other.start
        ? end
        : end >= other.end
        ? end + other._more
        : other.start;
    return _Edit(from, max(from, to), put);
  }
}
