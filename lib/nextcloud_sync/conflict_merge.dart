import 'dart:math' as math;
import 'dart:typed_data';

import 'package:anthorum_core/scanner.dart';

import 'line_merge.dart' show pairFewChanges;

/// Which copy the lines of a [ConflictBlock] come from.
enum ConflictSide { both, local, remote }

/// A run of whole lines, line endings included, in document order.
class ConflictBlock {
  const ConflictBlock.both(this.localText, this.remoteText)
    : side = ConflictSide.both;
  const ConflictBlock.local(this.localText)
    : side = ConflictSide.local,
      remoteText = '';
  const ConflictBlock.remote(this.remoteText)
    : side = ConflictSide.remote,
      localText = '';

  final ConflictSide side;

  /// The lines as this device has them; empty for a remote block.
  final String localText;

  /// The lines as the other side has them; empty for a local block. In a
  /// [ConflictSide.both] block it can differ from [localText] in line endings.
  final String remoteText;

  /// The lines to show or merge.
  String get text => side == ConflictSide.remote ? remoteText : localText;

  int get lineCount => _lines(text).length;
}

/// Above this many line pairs the changed middle is compared by its differences
/// ([pairFewChanges]); with too many of those it becomes one block per side.
const kMaxConflictLinePairs = 4000000;

/// Splits two copies of a text into the lines they share and the lines only
/// one of them has (longest common subsequence). Where both changed the same
/// place, this device's block comes first, then the other side's.
///
/// Lines are compared without their line endings, so a missing last newline
/// does not make the last line look changed. Copies that differ in nothing but
/// line endings get those lines as blocks, so either copy can still be chosen.
///
/// A task or passage that only one copy has is never split: two of them can
/// share their first and last line.
List<ConflictBlock> conflictBlocks(String local, String remote) {
  final here = identifiedCalls(local), there = identifiedCalls(remote);
  final a = _units(local, here, there), b = _units(remote, there, here);
  final ids = <String, int>{};
  Int32List number(List<String> lines) => Int32List.fromList([
    for (final line in lines)
      ids.putIfAbsent(
        _withoutEnding(line).replaceAll('\r\n', '\n'),
        () => ids.length,
      ),
  ]);
  final x = number(a), y = number(b);
  final out = _BlockBuilder(a, b);

  final shorter = math.min(a.length, b.length);
  var start = 0;
  while (start < shorter && x[start] == y[start]) {
    start++;
  }
  if (start == a.length && start == b.length) {
    for (var i = 0; i < a.length; i++) {
      a[i] == b[i] ? out.both(i, i) : out.changed(i, i + 1, i, i + 1);
    }
    return out.finish();
  }
  var endA = a.length, endB = b.length;
  while (endA > start && endB > start && x[endA - 1] == y[endB - 1]) {
    endA--;
    endB--;
  }

  for (var i = 0; i < start; i++) {
    out.both(i, i);
  }
  final n = endA - start, m = endB - start;
  if (n * m > kMaxConflictLinePairs) {
    final pairs = pairFewChanges(
      Int32List.sublistView(x, start, endA),
      Int32List.sublistView(y, start, endB),
    );
    if (pairs == null) {
      out.changed(start, endA, start, endB);
    } else {
      var j = 0;
      for (var i = 0; i < n; i++) {
        if (pairs[i] < 0) {
          out.changed(start + i, start + i + 1, 0, 0);
          continue;
        }
        if (j < pairs[i]) out.changed(0, 0, start + j, start + pairs[i]);
        out.both(start + i, start + pairs[i]);
        j = pairs[i] + 1;
      }
      if (j < m) out.changed(0, 0, start + j, start + m);
    }
  } else {
    // common[i * width + j]: longest common subsequence of the rest of both
    // copies from i and j. At most min(n, m) <= 2000, so 16 bits are enough.
    final width = m + 1;
    final common = Uint16List((n + 1) * width);
    for (var i = n - 1; i >= 0; i--) {
      for (var j = m - 1; j >= 0; j--) {
        common[i * width + j] = x[start + i] == y[start + j]
            ? common[(i + 1) * width + j + 1] + 1
            : math.max(common[(i + 1) * width + j], common[i * width + j + 1]);
      }
    }
    var i = 0, j = 0;
    while (i < n || j < m) {
      if (i < n && j < m && x[start + i] == y[start + j]) {
        out.both(start + i++, start + j++);
      } else if (j == m ||
          (i < n && common[(i + 1) * width + j] >= common[i * width + j + 1])) {
        out.changed(start + i, start + ++i, 0, 0);
      } else {
        out.changed(0, 0, start + j, start + ++j);
      }
    }
  }
  for (var i = endA, j = endB; i < a.length; i++, j++) {
    out.both(i, j);
  }
  return out.finish();
}

/// The text that keeps every block except those whose index is in [unticked].
///
/// With only the blocks of one copy left it is exactly that copy.
///
/// [remoteName] is given for a Typst page: what the screen calls the other
/// side. A header, task or passage both copies have then stays one call
/// ([mergeCallCopies]): where both changed a value, the other side's is kept in
/// a comment with that name.
String mergeConflictBlocks(
  List<ConflictBlock> blocks, {
  Set<int> unticked = const {},
  String? remoteName,
}) {
  bool kept(int i) => !unticked.contains(i);
  bool every(ConflictSide side, bool Function(int) test) => [
    for (var i = 0; i < blocks.length; i++)
      if (blocks[i].side == side) i,
  ].every(test);
  bool dropped(int i) => !kept(i);
  if (every(ConflictSide.local, kept) && every(ConflictSide.remote, dropped)) {
    return [for (final block in blocks) block.localText].join();
  }
  if (every(ConflictSide.remote, kept) && every(ConflictSide.local, dropped)) {
    return [for (final block in blocks) block.remoteText].join();
  }

  final newline = blocks.any((b) => b.localText.contains('\r\n'))
      ? '\r\n'
      : '\n';
  if (remoteName != null) {
    String copy(String Function(ConflictBlock) text) => [
      for (var i = 0; i < blocks.length; i++)
        if (blocks[i].side == ConflictSide.both || kept(i)) text(blocks[i]),
    ].join();
    final joined = _joinCalls(
      copy((block) => block.localText),
      copy((block) => block.remoteText),
      remoteName: remoteName,
      newline: newline,
    );
    if (joined != null) return joined;
  }
  final out = StringBuffer();
  var open = false; // the text so far does not end with a newline
  for (var i = 0; i < blocks.length; i++) {
    final block = blocks[i];
    if (block.side != ConflictSide.both && !kept(i)) continue;
    // The same lines with other line endings: one copy of them is enough.
    if (block.side == ConflictSide.remote &&
        i > 0 &&
        kept(i - 1) &&
        blocks[i - 1].side == ConflictSide.local &&
        _sameLines(blocks[i - 1].localText, block.remoteText)) {
      continue;
    }
    if (open) out.write(newline);
    out.write(block.text);
    open = !block.text.endsWith('\n');
  }
  return out.toString();
}

/// The lines of [text], with those of a call that [others] lacks as one.
List<String> _units(
  String text,
  List<IdentifiedCall> own,
  List<IdentifiedCall> others,
) {
  final keys = {for (final item in others) item.key};
  final shared = {
    for (final item in own)
      if (keys.contains(item.key)) item.call.start,
  };
  final out = <String>[];
  var at = 0;
  for (final call in locateTypstCalls(text, names: identifiedCallNames)) {
    final from = _lineStart(text, call.start);
    if (shared.contains(call.start) || from < at) continue;
    final to = _lineEnd(text, call.end);
    out
      ..addAll(_lines(text.substring(at, from)))
      ..add(text.substring(from, to));
    at = to;
  }
  return out..addAll(_lines(text.substring(at)));
}

/// The whole lines of both copies that hold the same calls.
class _SharedCalls {
  _SharedCalls(
    this.localStart,
    this.localEnd,
    this.remoteStart,
    this.remoteEnd,
  );

  int localStart, localEnd, remoteStart, remoteEnd;
  final pairs = <(IdentifiedCall, IdentifiedCall)>[];
}

/// Both copies of a page with every call they share written once, or null when
/// joining them line by line already does that.
String? _joinCalls(
  String local,
  String remote, {
  required String remoteName,
  required String newline,
}) {
  final others = {for (final item in identifiedCalls(remote)) item.key: item};
  var shared = <_SharedCalls>[];
  for (final item in identifiedCalls(local)) {
    final other = others[item.key];
    if (other == null) continue;
    shared.add(
      _SharedCalls(
        _lineStart(local, item.call.start),
        _lineEnd(local, item.call.end),
        _lineStart(remote, other.call.start),
        _lineEnd(remote, other.call.end),
      )..pairs.add((item, other)),
    );
  }
  // Calls on one line in either copy are handled together.
  for (var count = -1; count != shared.length;) {
    count = shared.length;
    shared = _joinOverlaps(shared, (s) => s.remoteStart, (s) => s.remoteEnd);
    shared = _joinOverlaps(shared, (s) => s.localStart, (s) => s.localEnd);
  }

  // The longest run that has the same order in both copies. A call that moved
  // stays where this device has it.
  final length = List.filled(shared.length, 1);
  for (var i = shared.length - 1; i >= 0; i--) {
    for (var j = i + 1; j < shared.length; j++) {
      if (shared[j].remoteStart > shared[i].remoteStart) {
        length[i] = math.max(length[i], length[j] + 1);
      }
    }
  }
  final inOrder = <_SharedCalls>[];
  var left = length.fold(0, math.max);
  for (var i = 0; i < shared.length; i++) {
    if (length[i] == left &&
        (inOrder.isEmpty || shared[i].remoteStart > inOrder.last.remoteStart)) {
      inOrder.add(shared[i]);
      left--;
    }
  }
  final moved = shared.toSet().difference(inOrder.toSet());
  if (moved.isEmpty &&
      shared.every(
        (s) => _sameLines(
          local.substring(s.localStart, s.localEnd),
          remote.substring(s.remoteStart, s.remoteEnd),
        ),
      )) {
    return null;
  }

  final out = StringBuffer();
  var open = false; // the text so far does not end with a newline
  void write(String text) {
    if (text.isEmpty) return;
    if (open) out.write(newline);
    out.write(text);
    open = !text.endsWith('\n');
  }

  String joined(_SharedCalls s) =>
      _joinShared(s, local, remote, remoteName: remoteName, newline: newline);

  // The lines between two shared places, without the calls that moved.
  void between(int localFrom, int localTo, int remoteFrom, int remoteTo) {
    final here = StringBuffer(), there = StringBuffer();
    for (final s in moved) {
      if (s.localStart < localFrom || s.localStart >= localTo) continue;
      here.write(local.substring(localFrom, s.localStart));
      final text = joined(s);
      here.write(text.endsWith('\n') ? text : '$text$newline');
      localFrom = s.localEnd;
    }
    here.write(local.substring(localFrom, localTo));
    final gone = moved
        .where((s) => s.remoteStart >= remoteFrom && s.remoteStart < remoteTo)
        .toList();
    gone.sort((a, b) => a.remoteStart.compareTo(b.remoteStart));
    for (final s in gone) {
      there.write(remote.substring(remoteFrom, s.remoteStart));
      remoteFrom = s.remoteEnd;
    }
    there.write(remote.substring(remoteFrom, remoteTo));
    write(mergeConflictBlocks(conflictBlocks('$here', '$there')));
  }

  var localAt = 0, remoteAt = 0;
  for (final s in inOrder) {
    between(localAt, s.localStart, remoteAt, s.remoteStart);
    write(joined(s));
    localAt = s.localEnd;
    remoteAt = s.remoteEnd;
  }
  between(localAt, local.length, remoteAt, remote.length);
  return out.toString();
}

/// This device's lines of [s] with the other side's calls joined into them.
String _joinShared(
  _SharedCalls s,
  String local,
  String remote, {
  required String remoteName,
  required String newline,
}) {
  final here = local.substring(s.localStart, s.localEnd);
  final there = remote.substring(s.remoteStart, s.remoteEnd);
  if (_sameLines(here, there)) return here;

  // The lines with a placeholder for every call.
  String around(String text, int start, Iterable<IdentifiedCall> calls) {
    final fromEnd = calls.toList()
      ..sort((a, b) => b.call.start.compareTo(a.call.start));
    for (final item in fromEnd) {
      text = text.replaceRange(
        item.call.start - start,
        item.call.end - start,
        '#${item.key}#',
      );
    }
    return text.trimRight();
  }

  var text = here;
  final below = <String>[];
  var sameAround =
      around(here, s.localStart, s.pairs.map((pair) => pair.$1)) ==
      around(there, s.remoteStart, s.pairs.map((pair) => pair.$2));
  if (sameAround) {
    for (final (item, other) in s.pairs.reversed) {
      final merged = mergeCallCopies(
        item.call.source,
        other.call.source,
        from: remoteName,
      );
      if (merged == null) {
        sameAround = false;
        break;
      }
      text = text.replaceRange(
        item.call.start - s.localStart,
        item.call.end - s.localStart,
        merged.source,
      );
      if (merged.below.isEmpty) continue;
      below.insertAll(
        0,
        // A task on one line is kept whole, ready to be put back.
        item.key == noteHeaderKey
            ? merged.below
            : sourceComment(other.call.source, remoteName),
      );
    }
  }
  if (!sameAround) {
    // The lines differ around the calls too: the other copy as a whole.
    text = here;
    below
      ..clear()
      ..addAll(sourceComment(there.trimRight(), remoteName));
  }
  if (below.isEmpty) return text;
  final indent = RegExp(r'[ \t]*').stringMatch(here)!;
  final ended = text.endsWith('\n');
  return [
    ended ? text : '$text$newline',
    for (var i = 0; i < below.length; i++)
      '$indent${below[i]}${ended || i < below.length - 1 ? newline : ''}',
  ].join();
}

/// [shared] by [start], with those that overlap put together.
List<_SharedCalls> _joinOverlaps(
  List<_SharedCalls> shared,
  int Function(_SharedCalls) start,
  int Function(_SharedCalls) end,
) {
  final out = <_SharedCalls>[];
  for (final s in [...shared]..sort((a, b) => start(a).compareTo(start(b)))) {
    if (out.isEmpty || start(s) >= end(out.last)) {
      out.add(s);
      continue;
    }
    final last = out.last;
    last
      ..localStart = math.min(last.localStart, s.localStart)
      ..localEnd = math.max(last.localEnd, s.localEnd)
      ..remoteStart = math.min(last.remoteStart, s.remoteStart)
      ..remoteEnd = math.max(last.remoteEnd, s.remoteEnd)
      ..pairs.addAll(s.pairs)
      ..pairs.sort((a, b) => a.$1.call.start.compareTo(b.$1.call.start));
  }
  return out;
}

int _lineStart(String text, int offset) =>
    offset == 0 ? 0 : text.lastIndexOf('\n', offset - 1) + 1;

int _lineEnd(String text, int offset) {
  final at = text.indexOf('\n', offset);
  return at < 0 ? text.length : at + 1;
}

/// Whole lines with their endings; the last one may have none.
List<String> _lines(String text) {
  final lines = <String>[];
  var from = 0;
  while (from < text.length) {
    final at = text.indexOf('\n', from);
    final to = at < 0 ? text.length : at + 1;
    lines.add(text.substring(from, to));
    from = to;
  }
  return lines;
}

String _withoutEnding(String line) => line.endsWith('\r\n')
    ? line.substring(0, line.length - 2)
    : line.endsWith('\n')
    ? line.substring(0, line.length - 1)
    : line;

bool _sameLines(String a, String b) {
  final left = _lines(a), right = _lines(b);
  if (left.length != right.length) return false;
  for (var i = 0; i < left.length; i++) {
    if (_withoutEnding(left[i]) != _withoutEnding(right[i])) return false;
  }
  return true;
}

/// Joins neighbouring lines of the same kind into blocks.
class _BlockBuilder {
  _BlockBuilder(this._a, this._b);

  final List<String> _a, _b;
  final _blocks = <ConflictBlock>[];
  final _bothLocal = StringBuffer(), _bothRemote = StringBuffer();
  final _local = StringBuffer(), _remote = StringBuffer();

  void both(int i, int j) {
    _flushChanged();
    _bothLocal.write(_a[i]);
    _bothRemote.write(_b[j]);
  }

  void changed(int fromA, int toA, int fromB, int toB) {
    _flushBoth();
    _local.writeAll(_a.getRange(fromA, toA));
    _remote.writeAll(_b.getRange(fromB, toB));
  }

  List<ConflictBlock> finish() {
    _flushBoth();
    _flushChanged();
    return _blocks;
  }

  void _flushBoth() {
    if (_bothLocal.isEmpty) return;
    _blocks.add(ConflictBlock.both('$_bothLocal', '$_bothRemote'));
    _bothLocal.clear();
    _bothRemote.clear();
  }

  void _flushChanged() {
    if (_local.isNotEmpty) _blocks.add(ConflictBlock.local('$_local'));
    if (_remote.isNotEmpty) _blocks.add(ConflictBlock.remote('$_remote'));
    _local.clear();
    _remote.clear();
  }
}
