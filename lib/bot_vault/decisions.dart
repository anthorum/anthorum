import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:anthorum_ui/diagnostics/app_log.dart';

Future<void> checkBotManifest(String path) async {
  final file = File('$path/bot-vault.json');
  if (!await file.exists()) {
    throw const FormatException('Missing bot-vault.json');
  }
  final manifest = jsonDecode(await file.readAsString());
  if (manifest is! Map ||
      manifest['schema'] is! int ||
      manifest['schema'] < 1) {
    throw const FormatException('Invalid bot vault manifest');
  }
  if (manifest['schema'] > 1) {
    throw const FormatException('Bot vault needs newer Anthorum');
  }
}

// Record locks are process-scoped on POSIX; flock also serializes isolates.
Future<T> _withIsolateLock<T>(String path, Future<T> Function() action) async {
  if (Platform.isWindows) return action();
  final libc = DynamicLibrary.process();
  final malloc = libc
      .lookupFunction<
        Pointer<Uint8> Function(IntPtr),
        Pointer<Uint8> Function(int)
      >('malloc');
  final free = libc
      .lookupFunction<
        Void Function(Pointer<Uint8>),
        void Function(Pointer<Uint8>)
      >('free');
  final open = libc
      .lookupFunction<
        Int32 Function(Pointer<Uint8>, Int32),
        int Function(Pointer<Uint8>, int)
      >('open');
  final flock = libc
      .lookupFunction<Int32 Function(Int32, Int32), int Function(int, int)>(
        'flock',
      );
  final close = libc.lookupFunction<Int32 Function(Int32), int Function(int)>(
    'close',
  );
  final errno = libc
      .lookupFunction<Pointer<Int32> Function(), Pointer<Int32> Function()>(
        Platform.isMacOS || Platform.isIOS
            ? '__error'
            : Platform.isAndroid
            ? '__errno'
            : '__errno_location',
      );
  await File(path).create();
  final bytes = utf8.encode(path);
  final pointer = malloc(bytes.length + 1);
  if (pointer == nullptr) throw StateError('Could not allocate lock path');
  pointer.asTypedList(bytes.length + 1).setAll(0, [...bytes, 0]);
  final fd = open(pointer, 0);
  free(pointer);
  if (fd < 0) throw FileSystemException('Could not open bot lock', path);
  try {
    while (flock(fd, 2 | 4) != 0) {
      final error = errno().value;
      // EWOULDBLOCK is 35 on Darwin and 11 on Linux/Android.
      if (error != (Platform.isMacOS || Platform.isIOS ? 35 : 11)) {
        throw FileSystemException(
          'Could not lock bot outbox (errno $error)',
          path,
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    try {
      return await action();
    } finally {
      flock(fd, 8);
    }
  } finally {
    close(fd);
  }
}

/// The person answered this item before, on another page or device. The bot
/// follows the first answer, so a second one would only look accepted.
class BotItemAnswered extends StateError {
  BotItemAnswered(String action)
    : super('You already answered this item: $action.');
}

/// Which items of the bot vaults have an answer, from their outboxes: the one
/// source for every list that asks. Read again when the vault's files changed
/// or an answer was given in this app.
class BotAnswers {
  BotAnswers(this._onChanged);

  /// Answers were read.
  final void Function() _onChanged;
  final _items = <String, Set<String>>{};
  final _readAt = <String, (int, int)>{};

  /// The answered items of the bot vault in [root], null until they are read.
  Set<String>? of(String root, int revision) {
    final stamp = (revision, BotVaultDecisions._given);
    if (_readAt[root] != stamp) {
      _readAt[root] = stamp;
      unawaited(_read(root, stamp));
    }
    return _items[root];
  }

  Future<void> _read(String root, (int, int) stamp) async {
    Set<String> items;
    try {
      items = await BotVaultDecisions(Directory(root)).decidedItems();
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('read bot answers', error, stack));
      items = _items[root] ?? const {};
      // Not read: asked again with the next build.
      if (_readAt[root] == stamp) _readAt[root] = (-1, -1);
      stamp = (-1, -1);
    }
    if (_readAt[root] != stamp) return;
    final before = _items[root];
    _items[root] = items;
    if (before == null ||
        before.length != items.length ||
        !before.containsAll(items)) {
      _onChanged();
    }
  }
}

class BotVaultDecisions {
  /// Answers written by this app since it started.
  static int _given = 0;

  BotVaultDecisions(this.root);
  final Directory root;

  Future<List<Map>> _validRows(String content) async {
    final lines = content.split('\n')..removeLast();
    final ids = <String>{};
    final rows = <Map>[];
    for (final line in lines) {
      try {
        final row = jsonDecode(line);
        if (row is Map &&
            row['schema'] is int &&
            row['schema'] == 1 &&
            row['id'] is String &&
            (row['id'] as String).isNotEmpty &&
            row['at'] is String &&
            (row['at'] as String).isNotEmpty &&
            row['item_id'] is String &&
            RegExp(
              r'^item-[a-zA-Z0-9_-]+$',
            ).hasMatch(row['item_id'] as String) &&
            {'accepted', 'rejected', 'dismissed'}.contains(row['action']) &&
            !ids.contains(row['id']) &&
            await File('${root.path}/items/${row['item_id']}.typ').exists()) {
          ids.add(row['id'] as String);
          rows.add(row);
        }
      } on FormatException {
        // Ignore rows the bot cannot consume.
      }
    }
    return rows;
  }

  Future<Set<String>> decidedItems() async {
    await checkBotManifest(root.path);
    final file = File('${root.path}/outbox/decisions.jsonl');
    if (!await file.exists()) return {};
    final rows = await _validRows(
      utf8.decode(await file.readAsBytes(), allowMalformed: true),
    );
    return rows.map((row) => row['item_id'] as String).toSet();
  }

  Future<void> record(String itemId, String action) async {
    if (!RegExp(r'^item-[a-zA-Z0-9_-]+$').hasMatch(itemId) ||
        !{'accepted', 'rejected', 'dismissed'}.contains(action)) {
      throw const FormatException('Invalid bot item or decision');
    }
    await checkBotManifest(root.path);
    final item = File('${root.path}/items/$itemId.typ');
    if (!await item.exists()) {
      throw FileSystemException('Bot item not found', item.path);
    }
    final dir = Directory('${root.path}/outbox');
    await dir.create(recursive: true);
    return _withIsolateLock('${dir.path}/.decisions.lock', () async {
      final file = await File(
        '${dir.path}/decisions.jsonl',
      ).open(mode: FileMode.append);
      try {
        await file.lock(FileLock.blockingExclusive);
        await checkBotManifest(root.path);
        await file.setPosition(0);
        var content = utf8.decode(
          await file.read(await file.length()),
          allowMalformed: true,
        );
        // A crash or half a sync cut the last row: end its line, so the next
        // row stands on its own. The bot passes over a broken one.
        if (content.isNotEmpty && !content.endsWith('\n')) {
          await file.setPosition(await file.length());
          await file.writeString('\n');
          content += '\n';
        }
        final rows = await _validRows(content);
        for (final row in rows) {
          if (row['item_id'] != itemId) continue;
          if (row['action'] == action) return;
          throw BotItemAnswered(row['action'] as String);
        }
        final random = Random.secure();
        final id = List.generate(
          16,
          (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
        await file.setPosition(await file.length());
        await file.writeString(
          '${jsonEncode({'schema': 1, 'id': id, 'item_id': itemId, 'at': DateTime.now().toUtc().toIso8601String(), 'action': action})}\n',
        );
        await file.flush();
      } finally {
        _given++;
        await file.close();
      }
    });
  }
}
