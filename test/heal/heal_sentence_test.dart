import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/heal_cards.dart';
import 'package:anthorum_core/anthorum_core.dart';

HealRecord _record(
  String detector, {
  String subject = 'notes/a.typ',
  String target = 'Ghost',
}) => HealRecord.proposed(
  detector: detector,
  tier: 1,
  at: '2026-11-29T12:00:00Z',
  device: 'test',
  subject: subject,
  edits: const [
    HealEdit(path: 'notes/a.typ', start: 0, before: 'old', after: 'new'),
  ],
  evidence: {'target': target},
);

void main() {
  test('create-page names the page and the linking note', () {
    final s = healSentence(_record('create-page'), 'Alpha note');
    expect(s.what, 'Make a page called “Ghost”');
    expect(s.where, 'linked from Alpha note');
    expect(s.change, contains('You get an empty page with this name.'));
  });

  test('a dead link goes and its words stay', () {
    for (final d in ['drop-link', 'deleted-target', 'empty-target']) {
      final s = healSentence(_record(d), 'Alpha note');
      expect(s.what, 'Remove a dead link', reason: d);
      expect(s.where, 'in Alpha note', reason: d);
      expect(s.change, contains('“old” leads'), reason: d);
      expect(s.change, contains('The words stay'), reason: d);
    }
  });

  test('a line that held only the dead link is said to go', () {
    final s = healSentence(
      HealRecord.proposed(
        detector: 'drop-link',
        tier: 2,
        at: '2026-11-29T12:00:00Z',
        device: 'test',
        subject: 'notes/a.typ',
        edits: const [
          HealEdit(
            path: 'notes/a.typ',
            start: 0,
            before: '- #anthorum.ref-note("x")[Ana]\n',
            after: '',
          ),
        ],
      ),
      'Alpha note',
    );
    expect(s.change, contains('“Ana”'));
    expect(s.change, contains('The line with this link goes away.'));
  });

  test('an unknown detector does not show its name', () {
    final s = healSentence(_record('x-y'), 'Alpha note');
    expect(s.what, 'Repair this page');
    expect(s.where, 'in Alpha note');
  });
}
