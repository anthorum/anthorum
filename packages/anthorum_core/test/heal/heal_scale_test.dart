// FR recheck 2026-12-03: on the P30's vault copy (11k notes, thousands of
// broken links) the Review sheet spent about 11 minutes in detectHeal and the
// app went "not responding": every detector walked all notes for every link.
import 'package:test/test.dart';
import 'package:anthorum_core/src/heal_detect.dart';
import 'package:anthorum_core/src/heal_record.dart';

import '../support/heal_test_support.dart';
import '../support/timing.dart';

void main() {
  test('detectHeal over 8,000 notes and 3,000 broken links is fast', () async {
    final notes = [
      for (var i = 0; i < 8000; i++)
        healNote('n$i', 'notes/n$i.typ', 'Note $i', aliases: ['alias $i']),
    ];
    final files = <String, String>{};
    final broken = <(String, String)>[];
    for (var f = 0; f < 300; f++) {
      final path = 'daily/d$f.typ';
      final body = StringBuffer('Day $f\n');
      for (var k = 0; k < 10; k++) {
        final i = f * 10 + k;
        // Every third link differs only in case from a title; the rest name
        // nothing in the vault.
        final target = i % 3 == 0 ? 'note $i' : 'Missing page $i';
        body.writeln('See #tylog.ref-note("$target")[that] here.');
        broken.add((path, target));
      }
      files[path] = body.toString();
    }
    final context = healCtx(notes: notes, files: files, broken: broken);
    final watch = Stopwatch()..start();
    final records = await detectHeal(
      context.index,
      (path) async => files[path]!,
      HealLedger(const []),
    );
    watch.stop();
    expect(records.where((r) => r.detector == 'case-only'), hasLength(1000));
    // Old code: 23 s on a Mac (minutes on a phone); now under 1 s.
    expect(watch.elapsed, lessThan(timeLimit(const Duration(seconds: 5))));
  }, timeout: const Timeout(Duration(minutes: 10)));
}
