import 'dart:math';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:flutter/services.dart';

/// One note's text while it is open on several devices.
class LiveText {
  /// Starts from [text]. Two devices that start from the same text hold the
  /// same state, so their later edits merge without doubling the text.
  LiveText(String text) {
    if (text.isEmpty) return;
    // The start text is one change with the same bytes on every device: a
    // fixed writer and a fixed time. Later edits use this copy's own id.
    const zero = '00000000-0000-4000-8000-000000000000';
    final peer = PeerId.parse(zero);
    final seed = CRDTDocument(peerId: peer);
    CRDTFugueTextHandler(seed, 'note').insert(0, text);
    _doc.applyChange(
      Change.fromPayloadBytes(
        id: OperationId.parse('$zero@1.0'),
        deps: {},
        author: peer,
        payloadBytes: seed.exportChanges().single.payloadBytes(),
      ),
    );
  }

  final CRDTDocument _doc = CRDTDocument();
  late final _text = CRDTFugueTextHandler(_doc, 'note');

  /// Changes that arrived before the ones they build on.
  final _waiting = <Change>{};

  String get text => _text.value;

  /// The user changed the text to [newText]. Returns the bytes to send to the
  /// other devices, or null when nothing changed.
  Uint8List? replace(String newText) {
    final old = text;
    if (old == newText) return null;
    final span = _Span(old, newText);
    // The library counts whole characters, not UTF-16 code units.
    final at = old.substring(0, span.start).runes.length;
    final removed = old.substring(span.start, span.oldEnd).runes.length;
    final before = _doc.version;
    _doc.runInTransaction(() {
      if (removed > 0) _text.delete(at, removed);
      if (span.newEnd > span.start) {
        _text.insert(at, newText.substring(span.start, span.newEnd));
      }
    });
    return _doc.binaryExportChanges(from: before);
  }

  /// Applies bytes another device sent (any order, repeats allowed). Returns
  /// null when the text did not change.
  LiveTextChange? apply(Uint8List update) {
    final old = text;
    _waiting.addAll(ChangeCodec.decodeBlobs(update).map(Change.fromBytes));
    var progress = true;
    while (progress) {
      progress = false;
      for (final change in _waiting.toList()) {
        try {
          _doc.applyChange(change);
          _waiting.remove(change);
          progress = true;
        } on CrdtException {
          // Something it builds on is not here yet.
        }
      }
    }
    final now = text;
    return old == now ? null : LiveTextChange(old, now);
  }
}

class LiveTextChange {
  LiveTextChange(String old, this.text) : _span = _Span(old, text);

  final String text;
  final _Span _span;

  /// Where a caret that stood at [offset] in the old text stands now.
  int moved(int offset) {
    if (offset < _span.start) return offset;
    if (offset >= _span.oldEnd) return offset + _span.newEnd - _span.oldEnd;
    return min(offset, _span.newEnd);
  }
}

/// [theirs] with the change from [before] to [mine] made in it too.
String mergedText({
  required String before,
  required String mine,
  required String theirs,
}) {
  final own = LiveText(before);
  final change = own.replace(mine);
  final text = LiveText(before)..replace(theirs);
  if (change != null) text.apply(change);
  return text.text;
}

/// [after] with the caret behind what differs from [before].
TextEditingValue editedValue(String before, String after) => TextEditingValue(
  text: after,
  selection: TextSelection.collapsed(offset: _Span(before, after).newEnd),
);

/// [old] with its text changed to [text]: the caret, the selection and the word
/// being composed stay on their characters.
TextEditingValue movedValue(TextEditingValue old, String text) {
  final change = LiveTextChange(old.text, text);
  final selection = old.selection;
  final composing = old.composing;
  return TextEditingValue(
    text: text,
    selection: selection.isValid
        ? selection.copyWith(
            baseOffset: change.moved(selection.baseOffset),
            extentOffset: change.moved(selection.extentOffset),
          )
        : selection,
    composing: composing.isValid
        ? TextRange(
            start: change.moved(composing.start),
            end: change.moved(composing.end),
          )
        : TextRange.empty,
  );
}

/// The changed part between two texts: [start] to [oldEnd] became [start] to
/// [newEnd]. Offsets are UTF-16 code units; a surrogate pair is never split.
class _Span {
  factory _Span(String old, String now) {
    final shortest = min(old.length, now.length);
    var start = 0;
    while (start < shortest && old.codeUnitAt(start) == now.codeUnitAt(start)) {
      start++;
    }
    if (start > 0 && _isHighSurrogate(old.codeUnitAt(start - 1))) start--;
    var end = 0;
    while (end < shortest - start &&
        old.codeUnitAt(old.length - 1 - end) ==
            now.codeUnitAt(now.length - 1 - end)) {
      end++;
    }
    if (end > 0 && _isLowSurrogate(old.codeUnitAt(old.length - end))) end--;
    return _Span._(start, old.length - end, now.length - end);
  }

  _Span._(this.start, this.oldEnd, this.newEnd);

  final int start;
  final int oldEnd;
  final int newEnd;

  static bool _isHighSurrogate(int unit) => unit >= 0xD800 && unit <= 0xDBFF;
  static bool _isLowSurrogate(int unit) => unit >= 0xDC00 && unit <= 0xDFFF;
}

/// [value] without the letter before the caret.
TextEditingValue letterTakenOut(TextEditingValue value) {
  final at = value.selection.extentOffset;
  return TextEditingValue(
    text: value.text.replaceRange(at - 1, at, ''),
    selection: TextSelection.collapsed(offset: at - 1),
  );
}
