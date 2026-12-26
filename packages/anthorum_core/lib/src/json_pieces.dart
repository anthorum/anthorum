import 'dart:convert';
import 'dart:typed_data';

/// How long a large JSON file is packed before whatever waits on this isolate
/// gets a turn: a question of the search must not wait for a whole file.
const _turn = Duration(milliseconds: 8);

/// Text gathered before it is handed on.
const _chunk = 32 * 1024;

/// Writes [parts] to [out] as `jsonEncode` would, in UTF-8, and closes [out].
/// A list, a lazy iterable or a map directly in [parts] is encoded entry by
/// entry, with a turn for others every few milliseconds, so it must not change
/// until this is done.
Future<void> writeJsonPieces(
  Map<String, Object?> parts,
  Sink<List<int>> out,
) async {
  final text = StringBuffer();
  final busy = Stopwatch()..start();
  for (final piece in jsonPieces(parts)) {
    text.write(piece);
    if (text.length < _chunk) continue;
    out.add(utf8.encode(text.toString()));
    text.clear();
    if (busy.elapsed < _turn) continue;
    await Future<void>.delayed(Duration.zero);
    busy.reset();
  }
  out
    ..add(utf8.encode(text.toString()))
    ..close();
}

/// The text of [parts] in order. A piece is never cut inside a string.
Iterable<String> jsonPieces(Map<String, Object?> parts) sync* {
  var comma = '{';
  for (final MapEntry(:key, :value) in parts.entries) {
    yield '$comma${jsonEncode(key)}:';
    comma = ',';
    switch (value) {
      case Map<String, Object?>():
        var next = '{';
        for (final entry in value.entries) {
          yield '$next${jsonEncode(entry.key)}:${jsonEncode(entry.value)}';
          next = ',';
        }
        yield value.isEmpty ? '{}' : '}';
      case Iterable<Object?>():
        var next = '[';
        for (final item in value) {
          yield '$next${jsonEncode(item)}';
          next = ',';
        }
        yield next == '[' ? '[]' : ']';
      default:
        yield jsonEncode(value);
    }
  }
  yield parts.isEmpty ? '{}' : '}';
}

/// Collects what is written to it.
class ByteCollector implements Sink<List<int>> {
  final _bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> data) => _bytes.add(data);

  @override
  void close() {}

  Uint8List take() => _bytes.takeBytes();
}
