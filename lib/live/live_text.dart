import 'dart:math';
import 'dart:typed_data';

import 'package:crdt_lf/crdt_lf.dart';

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
    return old == now ? null : LiveTextChange._(now, _Span(old, now));
  }

  /// Everything this copy holds, for a device that missed updates.
  Uint8List state() => _doc.binaryExportChanges();
}

class LiveTextChange {
  LiveTextChange._(this.text, this._span);

  final String text;
  final _Span _span;

  /// Where a caret that stood at [offset] in the old text stands now.
  int moved(int offset) {
    if (offset < _span.start) return offset;
    if (offset >= _span.oldEnd) return offset + _span.newEnd - _span.oldEnd;
    return min(offset, _span.newEnd);
  }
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
