import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync/line_merge.dart';

String? merge(
  String local,
  String remote, {
  String path = 'daily/2026/12/2026-12-11.typ',
  String? base,
}) {
  final bytes = mergeAddedLines(
    local: utf8.encode(local),
    remote: utf8.encode(remote),
    path: path,
    base: base == null ? null : utf8.encode(base),
  );
  return bytes == null ? null : utf8.decode(bytes);
}

void main() {
  const head = '#show: tylog.note.with(id: "2026-12-11", kind: "daily")\n\n';

  test('a line one device wrote twice stays twice', () {
    expect(
      merge('$head- 09:00 water\n- 09:00 water\n', '$head- 10:00 bread\n'),
      '$head- 09:00 water\n- 09:00 water\n- 10:00 bread\n',
    );
    expect(
      merge(
        '$head- 09:00 water\n- 09:00 water\n',
        '$head- 09:00 water\n- 10:00 bread\n',
      ),
      '$head- 09:00 water\n- 09:00 water\n- 10:00 bread\n',
    );
  });

  test('two devices adding entries to one daily keep both, in time order', () {
    // 2026-12-11: the PC added 17:38, the A24 17:45 to a fresh daily.
    expect(
      merge(
        '$head- 17:38 student Petya /loan esp32\n',
        '$head- 17:45 https://example.org/article\n',
      ),
      '$head- 17:38 student Petya /loan esp32\n- 17:45 https://example.org/article\n',
    );
    expect(
      merge(
        '$head- 17:45 https://example.org/article\n',
        '$head- 17:38 student Petya /loan esp32\n',
      ),
      '$head- 17:38 student Petya /loan esp32\n- 17:45 https://example.org/article\n',
      reason: 'the order does not depend on which side is local',
    );
  });

  test('additions in different places are all kept', () {
    expect(
      merge(
        '$head- 09:00 a\n- 10:00 b\n- 12:00 local\n',
        '$head- 09:00 a\n- 09:30 remote\n- 10:00 b\n',
      ),
      '$head- 09:00 a\n- 09:30 remote\n- 10:00 b\n- 12:00 local\n',
    );
  });

  test('an entry with continuation lines moves as one', () {
    expect(
      merge(
        '$head- 08:00 x\n- 11:00 local\n  more local\n',
        '$head- 08:00 x\n- 10:00 remote\n  more remote\n',
      ),
      '$head- 08:00 x\n- 10:00 remote\n  more remote\n- 11:00 local\n  more local\n',
    );
  });

  test('the same entry on both sides is kept once', () {
    expect(
      merge(
        '$head- 10:00 same\n- 11:00 local\n',
        '$head- 10:00 same\n- 12:00 remote\n',
      ),
      '$head- 10:00 same\n- 11:00 local\n- 12:00 remote\n',
    );
  });

  test('a line changed differently on both sides stays a conflict', () {
    expect(
      merge(
        '#show: tylog.note.with(title: "Local")\n- 10:00 a\n',
        '#show: tylog.note.with(title: "Remote")\n- 10:00 a\n',
      ),
      isNull,
    );
    expect(
      merge(
        '$head- one\n- local paragraph\n',
        '$head- one\n- remote paragraph\n',
      ),
      isNull,
      reason: 'untimed lines at the same place are a real disagreement',
    );
  });

  test('machine files, binary and mixed line endings are never merged', () {
    expect(
      merge('{"a":1}\n', '{"b":2}\n', path: '_system/reading/x.json'),
      isNull,
    );
    expect(merge('a\n', 'b\n', path: 'assets/photo.png'), isNull);
    expect(merge('$head- 10:00 a\r\n', '$head- 11:00 b\n'), isNull);
    expect(
      mergeAddedLines(local: [0xff, 0xfe], remote: [0x41], path: 'notes/x.typ'),
      isNull,
    );
  });

  test('CRLF files merge and keep CRLF', () {
    expect(
      merge(
        '${head.replaceAll('\n', '\r\n')}- 10:00 a\r\n',
        '${head.replaceAll('\n', '\r\n')}- 11:00 b\r\n',
      ),
      '${head.replaceAll('\n', '\r\n')}- 10:00 a\r\n- 11:00 b\r\n',
    );
  });

  group('with the base both sides last agreed on', () {
    const base = '$head- 09:00 a\n- 10:00 b\n- 11:00 c\n';

    test('a line one side deleted stays deleted', () {
      // Local deleted 10:00 b; remote added 12:00 d.
      const local = '$head- 09:00 a\n- 11:00 c\n';
      const remote = '$head- 09:00 a\n- 10:00 b\n- 11:00 c\n- 12:00 d\n';
      expect(
        merge(local, remote, base: base),
        '$head- 09:00 a\n- 11:00 c\n- 12:00 d\n',
      );
      expect(
        merge(remote, local, base: base),
        '$head- 09:00 a\n- 11:00 c\n- 12:00 d\n',
        reason: 'the same when the deleting side is remote',
      );
      expect(
        merge(local, remote),
        '$head- 09:00 a\n- 10:00 b\n- 11:00 c\n- 12:00 d\n',
        reason: 'without a base the deleted line comes back (old behaviour)',
      );
    });

    test('a line one side rewrote keeps the rewrite only', () {
      const local = '$head- 09:00 a\n- 10:00 b, fixed typo\n- 11:00 c\n';
      const remote = '$head- 09:00 a\n- 10:00 b\n- 11:00 c\n- 12:00 d\n';
      expect(
        merge(local, remote, base: base),
        '$head- 09:00 a\n- 10:00 b, fixed typo\n- 11:00 c\n- 12:00 d\n',
      );
    });

    test('a line both kept stays, when a line both added stands on its other '
        'side', () {
      const b2 = '$head= One\n= Two\n= Three\n';
      const local = '$head= One\n= Two\n= New\n= Three\n';
      const remote = '$head= One\n= New\n= Two\n= Three\n= Four\n';
      expect(merge(local, remote, base: b2), '$local= Four\n');
      expect(
        '= Two\n'.allMatches(merge(remote, local, base: b2)!),
        hasLength(1),
      );
    });

    test('two devices that each remove another copy of a line are asked', () {
      const b2 = '$head= Two\n= One\n= Three\n= Two\n';
      const local = '$head= One\n= Three\n= Two\n';
      const remote = '$head= Two\n= One\n= Three\n';
      expect(merge(local, remote, base: b2), isNull);
      expect(merge(remote, local, base: b2), isNull);
    });

    test('what both sides have, or one side added, is in every merge', () {
      var merges = 0;
      for (var seed = 0; seed < 20000; seed++) {
        final random = Random(seed);
        final before = [for (var i = 0; i < 5; i++) '- 1$i:00 line $i'];
        final both = ['- 20:00 both', '- 09:30 both early'];
        List<String> side(String name) {
          final lines = [...before];
          for (var i = 0; i < 3; i++) {
            final at = random.nextInt(lines.length + 1);
            switch (random.nextInt(4)) {
              case 0 when at < lines.length:
                lines.removeAt(at);
              case 1 when at < lines.length:
                lines[at] = '- 1$at:30 $name $i';
              case 2:
                lines.insert(at, '- 1$i:45 $name new $i');
              case _:
                final line = both[random.nextInt(2)];
                if (!lines.contains(line)) lines.insert(at, line);
            }
          }
          return lines;
        }

        final (local, remote) = (side('local'), side('remote'));
        // One side unchanged is no question for the merge.
        if ('$local' == '$before' || '$remote' == '$before') continue;
        String text(List<String> lines) => '$head${lines.join('\n')}\n';
        final merged = merge(text(local), text(remote), base: text(before));
        if (merged == null) continue;
        merges++;
        final there = merged.split('\n').toSet();
        for (final line in {...local, ...remote}) {
          final wanted =
              !before.contains(line) ||
              local.contains(line) && remote.contains(line);
          expect(
            there.contains(line),
            wanted,
            reason: 'seed $seed, "$line"\nlocal: $local\nremote: $remote',
          );
        }
      }
      expect(merges, greaterThan(5000));
    });

    test('a non-entry line rewritten on one side merges too', () {
      const b2 = '$head= Title\n\n- 09:00 a\n';
      expect(
        merge(
          '$head= New title\n\n- 09:00 a\n',
          '$head= Title\n\n- 09:00 a\n- 10:00 r\n',
          base: b2,
        ),
        '$head= New title\n\n- 09:00 a\n- 10:00 r\n',
      );
    });

    test('both sides rewriting the same line is still a conflict', () {
      expect(
        merge(
          '$head= Local title\n',
          '$head= Remote title\n',
          base: '$head= Title\n',
        ),
        isNull,
      );
    });

    test('a base in other line endings is ignored', () {
      const local = '$head- 09:00 a\n- 11:00 c\n';
      const remote = '$head- 09:00 a\n- 10:00 b\n- 11:00 c\n- 12:00 d\n';
      expect(
        merge(local, remote, base: base.replaceAll('\n', '\r\n')),
        '$head- 09:00 a\n- 10:00 b\n- 11:00 c\n- 12:00 d\n',
      );
    });
  });

  group('one side renamed the Typst helper', () {
    const old =
        '#import "/_system/tylog.typ" as tylog\n\n$head'
        '- 09:00 #tylog.ref-note("a")[A]\n- 10:00 b\n';
    final converted = old
        .replaceAll('tylog.typ" as tylog', 'anthorum.typ" as anthorum')
        .replaceAll('tylog.note', 'anthorum.note')
        .replaceAll('#tylog.', '#anthorum.');

    test('an edit made meanwhile lands in the renamed note', () {
      final edited = old.replaceFirst('- 10:00 b', '- 10:00 changed');
      final wanted = converted.replaceFirst('- 10:00 b', '- 10:00 changed');
      expect(merge(edited, converted, base: old), wanted);
      expect(merge(converted, edited, base: old), wanted);
    });

    test('an added entry lands there without a base too', () {
      expect(
        merge('$old- 11:00 #tylog.tag("x")\n', converted),
        '$converted- 11:00 #anthorum.tag("x")\n',
      );
    });

    test('nothing but the name differs: the new name stays', () {
      expect(merge(old, converted), converted);
      expect(merge(converted, old), converted);
    });
  });

  group('a long page', () {
    // 2026-12-26: a board of 3,560 lines got a new date on one device and five
    // other lines on the other, and stopped as a conflict for its length.
    List<String> board() => [
      for (var i = 0; i < 700; i++) ...[
        '#anthorum.task(',
        '  id: "t-$i",',
        '  status: "todo",',
        '  scheduled: "2026-12-24",',
        ')',
      ],
    ];
    const path = 'projects/board.typ';
    String text(List<String> lines) => '${lines.join('\n')}\n';

    test('edits in different places are all kept', () {
      final random = Random(7);
      for (var round = 0; round < 5; round++) {
        final base = board();
        final local = [...base];
        final remote = [...base];
        final both = [...base];
        // Every task belongs to one side, from the last to the first, so that
        // added and removed lines don't move what comes next.
        for (var task = 699; task >= 0; task -= 1 + random.nextInt(9)) {
          final side = random.nextBool() ? local : remote;
          for (final lines in [side, both]) {
            final at = lines.indexOf('  id: "t-$task",');
            switch (task % 3) {
              case 0:
                lines[at + 1] = '  status: "doing",';
              case 1:
                lines.removeAt(at + 2);
              default:
                lines.insert(at + 1, '  note: "new $task",');
            }
          }
        }
        final merged = merge(
          text(local),
          text(remote),
          path: path,
          base: text(base),
        );
        expect(merged, text(both), reason: 'round $round');
      }
    });

    test('one line changed on both sides stays a conflict', () {
      final local = board()..[1702] = '  status: "doing",';
      final remote = board()..[1702] = '  status: "done",';
      expect(
        merge(text(local), text(remote), path: path, base: text(board())),
        isNull,
      );
    });

    test('two pages with little in common stay a conflict', () {
      expect(
        merge(
          text([for (var i = 0; i < 2500; i++) 'mine $i']),
          text([for (var i = 0; i < 2500; i++) 'theirs $i']),
          path: path,
        ),
        isNull,
      );
    });
  });

  test('two choices of the repair device: the newer one holds', () {
    List<int> claim(String host, String at) =>
        utf8.encode('{"host":"$host","claimed_at":"$at"}');
    final old = claim('mac-1', '2026-12-01T10:00:00.000Z');
    final recent = claim('phone-1', '2026-12-20T10:00:00.000Z');
    for (final path in [
      '_system/heal/healer.json',
      '_system/heal/auto-healer.json',
    ]) {
      expect(isAppStatePath(path), isTrue);
      expect(newerReport(local: old, remote: recent, path: path), recent);
      expect(newerReport(local: recent, remote: old, path: path), recent);
    }
  });
}
