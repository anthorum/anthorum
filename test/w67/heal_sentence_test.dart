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
  test('create-page names the page, the linking note and the reason', () {
    final s = healSentence(_record('create-page'), 'Alpha note');
    expect(s.what, "Create page 'Ghost'");
    expect(s.where, 'linked from Alpha note');
    expect(s.why, 'the link points to a page that does not exist');
  });

  test('drop-link and deleted-target unlink the page', () {
    for (final d in ['drop-link', 'deleted-target']) {
      final s = healSentence(_record(d), 'Alpha note');
      expect(s.what, "Unlink 'Ghost'", reason: d);
      expect(s.where, 'in Alpha note', reason: d);
      expect(s.why, 'the page was deleted', reason: d);
    }
  });

  test('the other detectors say what they fix', () {
    const what = {
      'empty-target': 'Remove empty link',
      'journal-date': 'Fix date link',
      'literal-code': 'Show text literally',
      'case-only': 'Fix capitalisation of link',
      'md-path': 'Fix Markdown path link',
      'anchor': 'Fix heading link',
      'redirect': 'Point link to moved page',
      'raw-ref': 'Fix link inside code',
      'same-name': 'Link to the page of the same name',
      'needs-import': 'Page needs import',
    };
    for (final e in what.entries) {
      final s = healSentence(_record(e.key), 'Alpha note');
      expect(s.what, e.value, reason: e.key);
      expect(s.where, 'in Alpha note', reason: e.key);
      expect(s.why, isNotEmpty, reason: e.key);
    }
  });

  test('an unknown detector falls back to its name', () {
    final s = healSentence(_record('x-y'), 'Alpha note');
    expect(s.what, 'x-y');
    expect(s.where, 'in Alpha note');
  });
}
