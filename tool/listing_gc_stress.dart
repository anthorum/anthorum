// Stress for the Mac crash SR.3: loops over a list with one entry per vault
// file, as the vault check does, while other isolates of the group allocate.
// Every entry is compared with what was stored, so damage shows as
// "DAMAGED" (exit 3) or as a crash.
//
//   dart compile exe tool/listing_gc_stress.dart -o /tmp/stress
//   /tmp/stress <seconds> <entries> <big|chunk> <workers> <old objects>
// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';

class Entry {
  const Entry({
    required this.path,
    required this.isDirectory,
    this.size,
    this.modified,
  });
  final String path;
  final bool isDirectory;
  final int? size;
  final DateTime? modified;
}

class Chunked<E> extends ListBase<E> {
  final _c = <List<E>>[];
  var _n = 0;
  @override
  int get length => _n;
  @override
  set length(int v) => throw UnsupportedError('');
  @override
  E operator [](int i) => _c[i >> 12][i & 4095];
  @override
  void operator []=(int i, E v) => _c[i >> 12][i & 4095] = v;
  @override
  void add(E e) {
    if (_n & 4095 == 0) _c.add(<E>[]);
    _c.last.add(e);
    _n++;
  }
}

const sep = '\u0000';
String encode(int n) {
  final b = StringBuffer();
  for (var i = 0; i < n; i++) {
    b
      ..write('notes/2026/folder ${i % 97}/page number $i.typ')
      ..write(sep)
      ..write(i % 50 == 0 ? '1' : '0')
      ..write(sep)
      ..write(i)
      ..write(sep)
      ..write(1700000000000000 + i)
      ..write(sep);
  }
  return b.toString();
}

List<Entry> decode(String s, bool chunk) {
  final parts = s.split(sep);
  Entry at(int i) => Entry(
    path: parts[i],
    isDirectory: parts[i + 1] == '1',
    size: int.tryParse(parts[i + 2]),
    modified: switch (int.tryParse(parts[i + 3])) {
      null => null,
      final m => DateTime.fromMicrosecondsSinceEpoch(m),
    },
  );
  if (chunk) {
    final out = Chunked<Entry>();
    for (var i = 0; i + 3 < parts.length; i += 4) {
      out.add(at(i));
    }
    return out;
  }
  return [for (var i = 0; i + 3 < parts.length; i += 4) at(i)];
}

int check(List<Entry> list, bool Function()? cancelled, List<String> problems) {
  var i = 0;
  for (final e in list) {
    if (cancelled?.call() ?? false) return -1;
    if (e.isDirectory || !e.path.contains('.remote-conflict-')) {
      if (e.size != i || !e.path.endsWith(' $i.typ')) {
        stdout.writeln('DAMAGED at $i size=${e.size}');
        exit(3);
      }
      i++;
      continue;
    }
    problems.add(e.path);
  }
  return i;
}

Future<void> worker((SendPort, int, bool, int, int) a) async {
  final (port, n, chunk, id, old) = a;
  // Long-lived objects, some replaced each round, so old space fragments.
  final ballast = [
    for (var b = 0; b < old ~/ 1000; b++)
      [for (var i = 0; i < 1000; i++) '$b $i'],
  ];
  final keep = Queue<Object>();
  var rounds = 0;
  final gate = <int>[0];
  bool cancelled() => gate[0] > 1 << 40;
  while (true) {
    final listing = decode(await Isolate.run(() => encode(n)), chunk);
    final entries = chunk
        ? UnmodifiableListView(listing)
        : List<Entry>.unmodifiable(listing);
    // Index-like garbage and survivors between the passes.
    final index = <String, List<String>>{};
    for (var k = 0; k < 6; k++) {
      for (final e in entries) {
        if (k == 0) index[e.path] = e.path.split('/');
        gate[0] += e.path.substring(3).length & 1;
      }
      check(entries, cancelled, []);
      await Future<void>.delayed(Duration.zero);
    }
    port.send((id, index));
    for (var k = 0; k < 40; k++) {
      check(entries, cancelled, []);
      if (k % 8 == 0) await Future<void>.delayed(Duration.zero);
    }
    keep.add((entries, index));
    if (keep.length > 2) keep.removeFirst();
    for (var b = 0; b < ballast.length; b++) {
      for (var i = rounds % 2; i < 1000; i += 2) {
        ballast[b][i] = '$b $i $rounds';
      }
    }
    rounds++;
    port.send((id, rounds));
  }
}

Future<void> main(List<String> args) async {
  final secs = int.parse(args[0]), n = int.parse(args[1]);
  final chunk = args[2] == 'chunk', workers = int.parse(args[3]);
  final port = ReceivePort();
  final done = List.filled(workers, 0);
  final received = <Map<String, List<String>>>[];
  port.listen((m) {
    if (m case (int _, Map<String, List<String>> index)) {
      final table = <String, List<String>>{};
      for (final e in index.entries) {
        table.putIfAbsent(e.key.toLowerCase(), () => []).add(e.value.last);
      }
      received
        ..add(table)
        ..add(index);
      if (received.length > 6) received.removeRange(0, 2);
      return;
    }
    final (i, r) = m as (int, int);
    done[i] = r;
  });
  for (var i = 0; i < workers; i++) {
    await Isolate.spawn(worker, (
      port.sendPort,
      n,
      chunk,
      i,
      int.parse(args[4]),
    ), errorsAreFatal: true);
  }
  final watch = Stopwatch()..start();
  // Link-table-like work on the main isolate.
  final names = [for (var i = 0; i < n; i++) 'Page Number $i'];
  Map<String, List<String>>? last;
  var tables = 0;
  while (watch.elapsed.inSeconds < secs) {
    final m = <String, List<String>>{};
    for (final s in names) {
      m.putIfAbsent(s.toLowerCase(), () => []).add(s);
    }
    if (last != null && last.length != m.length) {
      print('MAP DAMAGED');
      exit(4);
    }
    last = m;
    tables++;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  print(
    'clean: ${args[2]} n=$n secs=$secs passes=$done tables=$tables rss=${ProcessInfo.currentRss >> 20}MB',
  );
  exit(0);
}
