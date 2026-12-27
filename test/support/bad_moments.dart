import 'dart:io';

import 'package:anthorum_ui/vault_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'temp_dir.dart';

/// What goes wrong at one write of an action.
enum BadMoment {
  /// That write is refused, as on a full disk; the ones after it go through.
  refused,

  /// The app is stopped there: nothing after it reaches the disk.
  stopped,

  /// The write goes through, and another program (a sync, an agent) then adds
  /// a line to a page. Not after the app's own notes in `.anthorum/`: those
  /// come between its last look at a page and the write, a few milliseconds
  /// that only a lock could close.
  changedOutside,
}

/// The disk of the app during one try.
class BadMomentStorage extends LocalVaultStorage {
  BadMomentStorage(super.root, this.moment, this.at, this.outside);

  final BadMoment? moment;

  /// The write it happens at, counted from 0; -1 is before the first.
  final int at;
  final Future<void> Function()? outside;

  /// The files written or deleted, in order.
  final writes = <String>[];

  Future<void> _write(String path, Future<void> Function() write) async {
    final number = writes.length;
    writes.add(path);
    if (moment == BadMoment.refused && number == at ||
        moment == BadMoment.stopped && number >= at) {
      throw FileSystemException('No write number $number', path);
    }
    await write();
    if (moment == BadMoment.changedOutside && number == at) await outside!();
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) =>
      _write(path, () => super.writeBytes(path, bytes));
  @override
  Future<void> appendBytes(String path, List<int> bytes) =>
      _write(path, () => super.appendBytes(path, bytes));
  @override
  Future<void> delete(String path) => _write(path, () => super.delete(path));
}

/// One try: the disk as the next start of the app finds it, and whether the
/// action said that it worked.
///
/// [outside] is the line another program added, when its page was there.
typedef BadTry = ({
  VaultStorage disk,
  bool worked,
  String when,
  List<String> outside,
});

/// Runs [act] again and again on a new folder made by [prepare], with one bad
/// moment at each of its writes, and [check]s the disk after each.
///
/// [act] answers false, or throws, when it tells the person that it did not
/// work. [outsideAt] is the page another program adds [outsideLine] to;
/// without it that moment is left out.
Future<void> everyBadMoment({
  required Future<void> Function(VaultStorage disk) prepare,
  required Future<bool> Function(BadMomentStorage storage) act,
  required Future<void> Function(BadTry result) check,
  String? outsideAt,
}) async {
  final problems = <String>[];

  Future<BadMomentStorage> run(BadMoment? moment, int at) async {
    final root = await Directory.systemTemp.createTemp('bad-moment-');
    try {
      final disk = LocalVaultStorage(root);
      await prepare(disk);
      final added = <String>[];
      Future<void> outside() async {
        final file = File('${root.path}/$outsideAt');
        if (!file.existsSync()) return;
        await file.writeAsString('$outsideLine\n', mode: FileMode.append);
        added.add(outsideLine);
      }

      final storage = BadMomentStorage(root, moment, at, outside);
      if (moment == BadMoment.changedOutside && at < 0) await outside();
      var worked = false;
      Object? error;
      try {
        worked = await act(storage).timeout(const Duration(seconds: 20));
      } catch (caught) {
        error = caught;
      }
      final when = moment == null
          ? 'nothing goes wrong'
          : '${moment.name} at write $at '
                '(${at < 0 ? 'before the first' : storage.writes.elementAtOrNull(at)})';
      if (moment == null && !worked) {
        fail('The action fails by itself: $error');
      }
      try {
        await check((
          disk: LocalVaultStorage(root),
          worked: worked,
          when: when,
          outside: added,
        ));
      } on TestFailure catch (failure) {
        problems.add('$when, worked: $worked, $error\n${failure.message}');
      }
      return storage;
    } finally {
      deleteTempDir(root);
    }
  }

  final writes = (await run(null, 0)).writes;
  expect(writes, isNotEmpty, reason: 'the action wrote nothing');
  for (final moment in BadMoment.values) {
    if (moment == BadMoment.changedOutside && outsideAt == null) continue;
    final first = moment == BadMoment.changedOutside ? -1 : 0;
    for (var at = first; at < writes.length; at++) {
      if (moment == BadMoment.changedOutside &&
          at >= 0 &&
          writes[at].startsWith('.anthorum/')) {
        continue;
      }
      await run(moment, at);
    }
  }
  if (problems.isNotEmpty) fail(problems.join('\n----\n'));
}

const outsideLine = 'Line of another program';

/// All files a person sees, and the copies the app shows them, by path.
Future<Map<String, String>> readableFiles(VaultStorage disk) async => {
  for (final entry in await disk.list(recursive: true))
    if (!entry.isDirectory &&
        RegExp(r'\.(typ|csv|json|jsonl|local|remote)$').hasMatch(entry.path))
      entry.path: await disk.readText(entry.path),
};
