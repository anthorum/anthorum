import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  test('one fix per candidate; picking rewrites every link form, undo restores', () {
    const source =
        '#tylog.ref-note("Lab")[the lab] and [[Lab]] and [[Lab|our lab]].\n'
        'Not [[Lab B]] nor #tylog.ref-note("Lab B")[b].\n'
        'A sample `[[Lab]]` stays; #tylog.ref-note("Lab")[[[Lab]]] is one edit.\n';
    final records = pickTargetRecords(
      path: 'notes/a.typ',
      source: source,
      target: 'Lab',
      ids: ['lab-1', 'lab-2'],
      at: '2026-12-21T16:00:00',
      device: 'test',
    );
    expect(records.map((r) => r.evidence['candidate']), ['lab-1', 'lab-2']);
    expect(records.first.detector, 'pick-target');
    final picked = applyEdits(source, records.last)!;
    expect(
      picked,
      '#tylog.ref-note("lab-2")[the lab] and [[lab-2|Lab]] and [[lab-2|our lab]].\n'
      'Not [[Lab B]] nor #tylog.ref-note("Lab B")[b].\n'
      'A sample `[[Lab]]` stays; #tylog.ref-note("lab-2")[[[Lab]]] is one edit.\n',
    );
    // As applyHealRecord stamps it before Undo can run.
    final applied = records.last.copyWith(
      shaAfter: {'notes/a.typ': healSha(picked)},
    );
    expect(revertEdits(picked, applied), source);
    expect(
      pickTargetRecords(
        path: 'notes/a.typ',
        source: 'no links',
        target: 'Lab',
        ids: ['lab-1'],
        at: '',
        device: '',
      ),
      isEmpty,
    );
  });
}
