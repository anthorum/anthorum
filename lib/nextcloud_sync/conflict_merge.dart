import 'dart:math' as math;
import 'dart:typed_data';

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

/// Above this many line pairs the changed middle is not compared line by line:
/// it becomes one block per side.
const kMaxConflictLinePairs = 4000000;

/// Splits two copies of a text into the lines they share and the lines only
/// one of them has (longest common subsequence). Where both changed the same
/// place, this device's block comes first, then the other side's.
///
/// Lines are compared without their line endings, so a missing last newline
/// does not make the last line look changed. Copies that differ in nothing but
/// line endings get those lines as blocks, so either copy can still be chosen.
List<ConflictBlock> conflictBlocks(String local, String remote) {
  final a = _lines(local), b = _lines(remote);
  final ids = <String, int>{};
  Int32List number(List<String> lines) => Int32List.fromList([
    for (final line in lines)
      ids.putIfAbsent(_withoutEnding(line), () => ids.length),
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
    out.changed(start, endA, start, endB);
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
String mergeConflictBlocks(
  List<ConflictBlock> blocks, {
  Set<int> unticked = const {},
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
