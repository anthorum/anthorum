import 'dart:async';
import 'dart:convert';

import 'storage.dart';

/// Which pages the engine is reading right now, kept on this device, so that a
/// page whose read ended the app twice in a row is not given to it again until
/// the page changes.
///
/// A page gets on disk only when its read takes longer than [after]: a quick
/// one costs no file write. The timer needs the reading isolate to be free,
/// which it is: the engine compiles on threads of its own.
///
/// Only the app keeps the note ([counts]). The background service only reads
/// the list, and the command line uses none, so stopping one of them never
/// blames a page. Keep one instance for as long as its process reads pages: a
/// note found by a new instance is one that an earlier run left.
///
/// A note that cannot be read or written changes nothing else.
class PageReads {
  PageReads(
    this.storage, {
    this.counts = true,
    this.after = const Duration(milliseconds: 200),
  });

  static const path = '.anthorum/page-reads.json';

  /// Ends in a row, on the same text, that take a page away from the engine.
  static const limit = 2;

  final VaultStorage storage;
  final bool counts;
  final Duration after;

  /// In work now, oldest first: page to content hash.
  final _reading = <String, String>{};

  /// The pages that are named in the file as in work.
  var _noted = <String>{};

  /// Page to content hash and ends counted; 0 is "Try again".
  var _ends = <String, (String, int)>{};

  var _started = false;
  var _quitting = false;
  Future<void> _last = Future.value();

  /// Reads the list; the first time, also counts what an earlier run left.
  Future<void> start() {
    final first = !_started;
    _started = true;
    return _update(
      count: first && counts,
      always: false,
      // Nothing to change: only the fresh list is wanted.
      change: (_) {},
    );
  }

  /// The engine does not get this text of [path] any more.
  bool skips(String path, String? hash) {
    final ended = _ends[path];
    return ended != null && ended.$1 == hash && ended.$2 >= limit;
  }

  /// "Try again" was asked for this text of [path] and it was not read yet.
  bool retries(String path, String? hash) =>
      _ends[path] == (hash, 0) && !_reading.containsKey(path);

  /// The engine starts on [path]. Call the result once the read is really
  /// over, with a result or an error; running past a time limit is not over.
  void Function() begin(String path, String hash) {
    if (!counts) return () {};
    _reading[path] = hash;
    final timer = Timer(after, () => unawaited(_update()));
    return () {
      timer.cancel();
      _reading.remove(path);
      if (_noted.contains(path) || _ends.containsKey(path)) {
        unawaited(_update(change: (ends) => ends.remove(path)));
      }
    };
  }

  /// Done when the changes asked for so far are on disk.
  Future<void> get written => _last;

  /// The app closes as it should: what is in work now is nobody's fault.
  Future<void> quit() {
    _quitting = true;
    return _last.then((_) => _noted.isEmpty ? null : _update());
  }

  /// "Try again": forgets the count of [paths], so they are read once more.
  Future<void> retry(Iterable<String> paths) => _update(
    change: (ends) {
      for (final path in paths) {
        final ended = ends[path];
        if (ended != null) ends[path] = (ended.$1, 0);
      }
    },
  );

  /// One change of the file at a time, on what the file holds now.
  Future<void> _update({
    void Function(Map<String, (String, int)> ends)? change,
    bool count = false,
    bool always = true,
  }) => _last = _last.then((_) async {
    try {
      var reading = <String, String>{};
      final ends = <String, (String, int)>{};
      if (await storage.exists(path)) {
        try {
          if (jsonDecode(await storage.readText(path)) case {
            'reading': final Map inWork,
            'ends': final Map counted,
          }) {
            for (final entry in counted.entries) {
              if (entry.value case [final String hash, final int times]) {
                ends['${entry.key}'] = (hash, times);
              }
            }
            reading = {
              for (final entry in inWork.entries)
                '${entry.key}': '${entry.value}',
            };
          }
        } on FormatException catch (_) {
          // Unreadable: started again from nothing.
        }
      }
      var write = always;
      if (count && reading.isNotEmpty) {
        // The oldest one only. One engine reads one page at a time, so the
        // others waited behind it or were quick.
        final MapEntry(:key, :value) = reading.entries.first;
        final before = ends[key];
        ends[key] = (value, before?.$1 == value ? before!.$2 + 1 : 1);
        reading = {};
        write = true;
      }
      change?.call(ends);
      _ends = ends;
      if (!write) return;
      // A run that keeps no note leaves the one in the file alone.
      if (counts) reading = _quitting ? {} : Map.of(_reading);
      _noted = reading.keys.toSet();
      await storage.writeText(
        path,
        jsonEncode({
          'reading': reading,
          'ends': {
            for (final MapEntry(:key, :value) in ends.entries)
              key: [value.$1, value.$2],
          },
        }),
      );
    } on Exception catch (_) {
      // Never stops a scan.
    }
  });
}
