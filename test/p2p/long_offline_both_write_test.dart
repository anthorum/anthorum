import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/nextcloud_sync/conflict_merge.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/vault.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

/// Two paired devices with one box stay apart for five days, both write into
/// the same day pages, then sync. A syncs against what B serves, through a
/// line that can be cut.

const _days = [1, 2, 3, 4, 5];

String _day(int day) => 'daily/2026/12/2026-12-0$day.typ';

/// A's entries have even minutes and B's odd ones, so by time they alternate.
String _line(String who, int day, int n, {required bool timed}) {
  const chores = ['watered the plants', 'fed the cat', 'made soup'];
  final minute = 10 + n * 2 + (who == 'A' ? 0 : 1);
  final time = timed ? '09:$minute ' : '';
  return '- $time$who ${chores[n % 3]} ($day.$n)';
}

/// The connection from A to B's server, which can break.
class _Line {
  _Line(this.to);

  final int to;
  late final ServerSocket socket;
  var cuts = 0;
  var _dead = false;
  int? _bytes;
  int? _put;
  var _half = false;
  var _puts = 0;

  /// The line works again, until it breaks after [bytes] bytes, halfway into
  /// the [halfOfPut]th upload, or before the reply to the [replyOfPut]th one.
  void heal({int? bytes, int? halfOfPut, int? replyOfPut}) {
    _dead = false;
    _bytes = bytes;
    _put = halfOfPut ?? replyOfPut;
    _half = halfOfPut != null;
    _puts = 0;
  }

  Future<void> start() async {
    socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    socket.listen((client) async {
      final server = await Socket.connect(InternetAddress.loopbackIPv4, to);
      var loseReply = false;
      void drop() {
        client.destroy();
        server.destroy();
      }

      void cut(Uint8List data, int keep, Socket target) {
        _dead = true;
        cuts++;
        target.add(data.sublist(0, keep));
        target.flush().whenComplete(drop).ignore();
      }

      void pass(Uint8List data, Socket target) {
        if (_dead) return drop();
        final left = _bytes;
        if (left != null && data.length > left) return cut(data, left, target);
        if (left != null) _bytes = left - data.length;
        target.add(data);
      }

      client.done.ignore();
      server.done.ignore();
      client.listen(
        (data) {
          if (String.fromCharCodes(data.take(4)) == 'PUT ' && ++_puts == _put) {
            if (_half) return cut(data, data.length ~/ 2, server);
            loseReply = true;
          }
          pass(data, server);
        },
        onError: (_) => drop(),
        onDone: drop,
      );
      server.listen(
        (data) {
          if (loseReply) return cut(data, 0, client);
          pass(data, client);
        },
        onError: (_) => drop(),
        onDone: drop,
      );
    });
  }
}

class _Pair {
  _Pair(this.a, this.b, this.line, this.config);

  final Vault a;
  final Vault b;
  final _Line line;
  final NextcloudConfig config;

  static Future<_Pair> open() async {
    final root = await Directory.systemTemp.createTemp('p2p-long-');
    addTearDown(() => deleteTempDir(root));
    final vaults = <Vault>[];
    for (final name in ['a', 'b']) {
      final vault = Vault(await Directory('${root.path}/$name').create());
      await vault.ensureCreated();
      vaults.add(vault);
    }
    final [a, b] = vaults;
    final server = VaultDavServer(
      storage: b.storage,
      password: 'secret',
      generation: b.writeGeneration,
    );
    final line = _Line(await server.start());
    addTearDown(server.close);
    await line.start();
    addTearDown(line.socket.close);
    return _Pair(
      a,
      b,
      line,
      NextcloudConfig(
        serverUrl:
            'http://127.0.0.1:${line.socket.port}${VaultDavServer.rootPath}',
        username: 'peer',
        password: 'secret',
        kind: 'peer',
        peerId: 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6',
      ),
    );
  }

  Future<void> sync() async {
    await NextcloudSync(config).sync(a);
  }

  Future<void> syncTwice() async {
    await sync();
    await sync();
  }

  /// Types [lines] at the end of the page, as a new page where there is none.
  Future<void> add(Vault vault, int day, List<String> lines) async {
    final path = _day(day);
    final text = await vault.storage.exists(path)
        ? await vault.storage.readText(path)
        : emptyDailyTemplate(path)!;
    await vault.saveNote(path, '$text${lines.join('\n')}\n');
  }

  Future<void> edit(Vault vault, int day, String from, String to) async {
    final text = await vault.storage.readText(_day(day));
    expect(text, contains('$from\n'));
    await vault.saveNote(_day(day), text.replaceFirst('$from\n', '$to\n'));
  }

  /// The typed lines of a page, without the header and empty lines.
  Future<List<String>> lines(Vault vault, int day) async {
    final text = await vault.storage.readText(_day(day));
    return [
      for (final line in text.split('= 2026-12-0$day\n').last.split('\n'))
        if (line.isNotEmpty) line,
    ];
  }

  Future<List<int>> asked() async {
    final conflicts = await loadSyncConflicts(a);
    return [
      for (final day in _days)
        if (conflicts.any((c) => c.path == _day(day))) day,
    ];
  }

  /// Both devices hold the same text, with exactly [wanted] in this order.
  Future<void> expectBoth(int day, List<String> wanted) async {
    expect(await lines(a, day), wanted, reason: 'day $day on A');
    expect(
      await b.storage.readText(_day(day)),
      await a.storage.readText(_day(day)),
      reason: 'day $day',
    );
  }

  /// While sync asks, each device still has its own text, and A's question
  /// holds B's.
  Future<void> expectAsked(
    int day, {
    required List<String> onA,
    required List<String> onB,
  }) async {
    expect(await lines(a, day), onA, reason: 'day $day on A');
    expect(await lines(b, day), onB, reason: 'day $day on B');
    final question = (await loadSyncConflicts(
      a,
    )).singleWhere((c) => c.path == _day(day));
    expect(
      await a.storage.readText(question.remoteSnapshot!),
      await b.storage.readText(_day(day)),
    );
  }

  /// The person answers every question with "keep both".
  Future<void> keepBoth() async {
    for (final conflict in await loadSyncConflicts(a)) {
      await NextcloudSync(config).resolveConflict(
        a,
        conflict,
        SyncConflictResolution.merge,
        mergedText: mergeConflictBlocks(
          conflictBlocks(
            await a.storage.readText(conflict.path),
            await a.storage.readText(conflict.remoteSnapshot!),
          ),
        ),
      );
    }
    await syncTwice();
    expect(await loadSyncConflicts(a), isEmpty);
  }
}

void main() {
  for (final timed in [true, false]) {
    final kind = timed ? 'timed entries' : 'plain lines';
    List<String> lines(String who, int day, List<int> ns) => [
      for (final n in ns) _line(who, day, n, timed: timed),
    ];

    test('(1) a page both had, both append at the end: $kind', () async {
      final pair = await _Pair.open();
      final shared = [for (final day in _days) '- 08:00 both began ($day)'];
      for (final day in _days) {
        await pair.add(pair.a, day, [shared[day - 1]]);
      }
      await pair.sync();
      for (final day in _days) {
        await pair.add(pair.a, day, lines('A', day, [1, 2, 3]));
        await pair.add(pair.b, day, lines('B', day, [1, 2, 3]));
      }
      await pair.syncTwice();
      if (timed) {
        expect(await pair.asked(), isEmpty);
      } else {
        expect(await pair.asked(), _days);
        for (final day in _days) {
          await pair.expectAsked(
            day,
            onA: [
              shared[day - 1],
              ...lines('A', day, [1, 2, 3]),
            ],
            onB: [
              shared[day - 1],
              ...lines('B', day, [1, 2, 3]),
            ],
          );
        }
        await pair.keepBoth();
      }
      for (final day in _days) {
        final mine = lines('A', day, [1, 2, 3]);
        final theirs = lines('B', day, [1, 2, 3]);
        await pair.expectBoth(day, [
          shared[day - 1],
          if (timed)
            for (var i = 0; i < 3; i++) ...[mine[i], theirs[i]]
          else ...[...mine, ...theirs],
        ]);
      }
    });

    test('(2, 3) new on each device, then both append again: $kind', () async {
      final pair = await _Pair.open();
      for (final day in _days) {
        await pair.add(pair.a, day, lines('A', day, [1, 2]));
        await pair.add(pair.b, day, lines('B', day, [1, 2]));
      }
      await pair.syncTwice();
      expect(await pair.asked(), isEmpty);
      List<String> first(int day) {
        final mine = lines('A', day, [1, 2]);
        final theirs = lines('B', day, [1, 2]);
        return timed
            ? [mine[0], theirs[0], mine[1], theirs[1]]
            : [...mine, ...theirs];
      }

      for (final day in _days) {
        await pair.expectBoth(day, first(day));
      }

      // B's new entries have an earlier time than the ones merged above.
      for (final day in _days) {
        await pair.add(pair.a, day, lines('A', day, [4, 5]));
        await pair.add(pair.b, day, lines('B', day, [0, 3]));
      }
      await pair.syncTwice();
      if (timed) {
        expect(await pair.asked(), isEmpty);
      } else {
        expect(await pair.asked(), _days);
        for (final day in _days) {
          await pair.expectAsked(
            day,
            onA: [
              ...first(day),
              ...lines('A', day, [4, 5]),
            ],
            onB: [
              ...first(day),
              ...lines('B', day, [0, 3]),
            ],
          );
        }
        await pair.keepBoth();
      }
      for (final day in _days) {
        final mine = lines('A', day, [4, 5]);
        final theirs = lines('B', day, [0, 3]);
        await pair.expectBoth(day, [
          ...first(day),
          if (timed) ...[
            theirs[0],
            theirs[1],
            ...mine,
          ] else ...[
            ...mine,
            ...theirs,
          ],
        ]);
      }
    });

    test('an answer under a line in the middle merges: $kind', () async {
      final pair = await _Pair.open();
      final start = lines('A', 1, [1, 2]);
      await pair.add(pair.a, 1, start);
      await pair.sync();
      await pair.add(pair.a, 1, lines('A', 1, [3]));
      await pair.edit(pair.b, 1, start[0], '${start[0]}\n  B: thanks');
      await pair.syncTwice();
      expect(await pair.asked(), isEmpty);
      await pair.expectBoth(1, [
        start[0],
        '  B: thanks',
        start[1],
        ...lines('A', 1, [3]),
      ]);
    });

    test('an answer under the last line, while the other appends, asks: '
        '$kind', () async {
      final pair = await _Pair.open();
      final start = lines('A', 1, [1]);
      final more = lines('A', 1, [2]);
      await pair.add(pair.a, 1, start);
      await pair.sync();
      await pair.add(pair.a, 1, more);
      await pair.add(pair.b, 1, ['  B: thanks']);
      await pair.syncTwice();
      expect(await pair.asked(), [1]);
      await pair.expectAsked(
        1,
        onA: [...start, ...more],
        onB: [...start, '  B: thanks'],
      );
      // "Keep both" puts this device first: the answer lands under the wrong
      // line, and is neither lost nor doubled.
      await pair.keepBoth();
      await pair.expectBoth(1, [...start, ...more, '  B: thanks']);
    });

    test('(4) one edits a line, the other appends: $kind', () async {
      final pair = await _Pair.open();
      final start = lines('A', 1, [1, 2]);
      await pair.add(pair.a, 1, start);
      await pair.sync();
      await pair.add(pair.a, 1, lines('A', 1, [3]));
      await pair.edit(pair.b, 1, start[0], '${start[0]} twice');
      await pair.syncTwice();
      expect(await pair.asked(), isEmpty);
      await pair.expectBoth(1, [
        '${start[0]} twice',
        start[1],
        ...lines('A', 1, [3]),
      ]);
    });
  }

  /// A and B rewrite the end of the one line that both have.
  Future<(_Pair, String)> bothEdit({required bool timed}) async {
    final pair = await _Pair.open();
    final start = _line('A', 1, 1, timed: timed);
    await pair.add(pair.a, 1, [start]);
    await pair.sync();
    await pair.edit(pair.a, 1, start, '$start early');
    await pair.edit(pair.b, 1, start, '$start late');
    await pair.syncTwice();
    return (pair, start);
  }

  test('(4) both edit one plain line: asks', () async {
    final (pair, start) = await bothEdit(timed: false);
    expect(await pair.asked(), [1]);
    await pair.expectAsked(1, onA: ['$start early'], onB: ['$start late']);
  });

  test('(4) both edit one timed entry: both versions are on both', () async {
    final (pair, start) = await bothEdit(timed: true);
    expect(await pair.asked(), isEmpty);
    await pair.expectBoth(1, ['$start early', '$start late']);
  });

  test(
    '(4) both edit one timed entry: it is not doubled without asking',
    () async {
      final (pair, _) = await bothEdit(timed: true);
      expect(await pair.lines(pair.a, 1), hasLength(1));
    },
    skip:
        'KNOWN FAULT: two versions of one timed entry are taken for two new '
        'entries (lib/nextcloud_sync/line_merge.dart:127)',
  );

  for (final timed in [true, false]) {
    test(
      'the same words typed on both devices stay twice: '
      '${timed ? 'timed entry' : 'plain line'}',
      () async {
        final pair = await _Pair.open();
        await pair.add(pair.a, 1, ['- began']);
        await pair.sync();
        final same = timed
            ? '- 09:00 watered the plants'
            : '- watered the plants';
        await pair.add(pair.a, 1, [same]);
        await pair.add(pair.b, 1, [same, if (!timed) '- fed the cat']);
        await pair.add(pair.a, 1, [if (timed) '- 10:00 fed the cat']);
        await pair.syncTwice();
        expect(
          (await pair.lines(pair.a, 1)).where((line) => line == same),
          hasLength(2),
        );
      },
      skip:
          'KNOWN FAULT: the same line added on both devices is kept once, as '
          'meant by the merge (lib/nextcloud_sync/line_merge.dart:'
          '${timed ? 353 : 138})',
    );
  }

  /// Five days of both writing, then a line that breaks again and again while
  /// both go on writing. Returns what each of them wrote, per day.
  Future<(_Pair, Map<int, List<String>>, Map<int, List<String>>)> broken({
    required bool timed,
  }) async {
    final pair = await _Pair.open();
    final mine = {for (final day in _days) day: <String>[]};
    final theirs = {for (final day in _days) day: <String>[]};
    Future<void> write(int day, int n) async {
      for (final (vault, who, all) in [
        (pair.a, 'A', mine),
        (pair.b, 'B', theirs),
      ]) {
        final line = _line(who, day, n, timed: timed);
        all[day]!.add(line);
        await pair.add(vault, day, [line]);
      }
    }

    for (final day in _days) {
      await write(day, 1);
    }
    final breaks = <void Function()>[
      () => pair.line.heal(bytes: 1200),
      () => pair.line.heal(bytes: 12000),
      () => pair.line.heal(halfOfPut: 1),
      () => pair.line.heal(replyOfPut: 1),
      () => pair.line.heal(halfOfPut: 3),
      () => pair.line.heal(replyOfPut: 2),
    ];
    for (final (i, breakLine) in breaks.indexed) {
      breakLine();
      final before = pair.line.cuts;
      try {
        await pair.sync();
      } on HttpException {
        // The line broke.
      }
      expect(pair.line.cuts, before + 1, reason: 'break ${i + 1}');
      await write(i % 5 + 1, i + 2);
    }
    pair.line.heal();
    await pair.syncTwice();
    return (pair, mine, theirs);
  }

  test('(5) the connection breaks six times: timed entries merge', () async {
    final (pair, mine, theirs) = await broken(timed: true);
    expect(await pair.asked(), isEmpty);
    for (final day in _days) {
      // Which break let a day through decides only the order.
      final text = await pair.lines(pair.a, day);
      expect(text, unorderedEquals([...mine[day]!, ...theirs[day]!]));
      await pair.expectBoth(day, text);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test(
    '(5) the connection breaks six times: plain lines lose nothing',
    () async {
      final (pair, mine, theirs) = await broken(timed: false);
      // A page that got through before both wrote again is asked about; which
      // days those are depends on what each break let pass, also none.
      for (final day in await pair.asked()) {
        final onA = await pair.lines(pair.a, day);
        final onB = await pair.lines(pair.b, day);
        expect(onA, containsAll(mine[day]!));
        expect(onB, containsAll(theirs[day]!));
        expect(onA.toSet(), hasLength(onA.length));
        expect(onB.toSet(), hasLength(onB.length));
      }
      await pair.keepBoth();
      for (final day in _days) {
        final text = await pair.lines(pair.a, day);
        expect(text, unorderedEquals([...mine[day]!, ...theirs[day]!]));
        await pair.expectBoth(day, text);
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
