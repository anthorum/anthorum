import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/storage.dart' show writeFileAtomic;
import 'package:anthorum_core/anthorum_core.dart'
    show UsageCount, decodeUsage, encodeUsage;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

/// Counts letters typed and the way scrolled for the year recap. Two additions
/// per event; the file is written when the app leaves the screen and once in a
/// while, never per key. It keeps numbers only, on this device.
class UsageCounter {
  UsageCounter({this._file});

  /// The app's own counter.
  static final instance = UsageCounter();

  /// Growth of a note by more than this in one step is a paste or an insert.
  /// A phone keyboard that swipes puts in a word at a time.
  static const longestWord = 24;

  static const _keepAfterLetters = 500;
  static const _keepAfterMetres = 50.0;

  File? _file;
  int _letters = 0;
  double _metres = 0;
  Future<void> _tail = Future<void>.value();

  /// A note's text changed from [before] to [after] characters.
  void typed(int before, int after) {
    final grown = after - before;
    if (grown <= 0 || grown > longestWord) return;
    _letters += grown;
    if (_letters >= _keepAfterLetters) flush();
  }

  /// For a [NotificationListener] around the whole app; never stops the
  /// notification.
  bool scrolled(ScrollUpdateNotification notification) {
    final delta = notification.scrollDelta?.abs() ?? 0;
    // A jump over more than a screen is the app moving, not the reader.
    if (notification.metrics.axis == Axis.vertical &&
        delta <= notification.metrics.viewportDimension) {
      _metres += delta * metresPerPixel;
      if (_metres >= _keepAfterMetres) flush();
    }
    return false;
  }

  /// A logical pixel on the screen: phones have about 160 to the inch,
  /// computers about 110.
  static double get metresPerPixel => switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS => 0.0254 / 160,
    _ => 0.0254 / 110,
  };

  /// Adds what was counted to the file.
  Future<void> flush() {
    final letters = _letters, metres = _metres;
    _letters = 0;
    _metres = 0;
    if (letters == 0 && metres == 0) return _tail;
    return _tail = _tail.then((_) async {
      try {
        final now = DateTime.now();
        final file = await _open();
        final years = await _read(file);
        years[now.year] = (years[now.year] ?? const UsageCount()).plus(
          letters,
          metres,
          now,
        );
        // Whole or not at all: a phone may stop the app at any moment.
        await writeFileAtomic(file, utf8.encode(encodeUsage(years)));
      } catch (_) {
        // A count for fun must never get in the way of a note.
      }
    });
  }

  /// What this device counted in [year], the last minutes included.
  Future<UsageCount> of(int year) async {
    await flush();
    try {
      return (await _read(await _open()))[year] ?? const UsageCount();
    } catch (_) {
      return const UsageCount();
    }
  }

  Future<File> _open() async => _file ??= File(
    '${(await getApplicationSupportDirectory()).path}/usage.json',
  );

  Future<Map<int, UsageCount>> _read(File file) async =>
      await file.exists() ? decodeUsage(await file.readAsString()) : {};
}
