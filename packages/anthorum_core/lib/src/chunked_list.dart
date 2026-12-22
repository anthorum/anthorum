import 'dart:collection';

/// A list kept in blocks of [chunkSize] instead of one array.
///
/// For lists with an item per vault file. Dart gives an array of 32,768 or
/// more items its own heap page and garbage-collects it on a separate path.
/// The Mac crashes of 18 and 22 December 2026 all read damaged memory near
/// such arrays (SR.3). That is a suspicion, not a proven cause.
class ChunkedList<E> extends ListBase<E> {
  ChunkedList();

  ChunkedList.of(Iterable<E> items) {
    addAll(items);
  }

  static const chunkSize = 4096;

  final _chunks = <List<E>>[];
  var _length = 0;

  @override
  int get length => _length;

  /// Shrinks the list; growing it needs a nullable [E].
  @override
  set length(int value) {
    RangeError.checkNotNegative(value, 'length');
    while (_length < value) {
      add(null as E);
    }
    if (value == _length) return;
    final chunks = (value + chunkSize - 1) ~/ chunkSize;
    _chunks.length = chunks;
    if (chunks > 0) _chunks.last.length = value - (chunks - 1) * chunkSize;
    _length = value;
  }

  @override
  E operator [](int index) {
    RangeError.checkValidIndex(index, this, null, _length);
    return _chunks[index ~/ chunkSize][index % chunkSize];
  }

  @override
  void operator []=(int index, E value) {
    RangeError.checkValidIndex(index, this, null, _length);
    _chunks[index ~/ chunkSize][index % chunkSize] = value;
  }

  @override
  void add(E element) {
    if (_length % chunkSize == 0) _chunks.add(<E>[]);
    _chunks.last.add(element);
    _length++;
  }

  @override
  void addAll(Iterable<E> iterable) {
    // A list added to itself must not grow while it is read.
    final items = identical(iterable, this) ? toList() : iterable;
    for (final item in items) {
      add(item);
    }
  }
}
