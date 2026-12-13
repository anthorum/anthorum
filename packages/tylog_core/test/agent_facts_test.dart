import 'dart:convert';

import 'package:test/test.dart';
import 'package:tylog_core/tylog_core.dart';

void main() {
  RepoMap map({String commit = 'feedbeef00', RepoMapChange? change}) {
    final m = buildRepoMap(
      {
        'lib/sync.dart': utf8.encode(
          'class SyncMerge {}\nvoid mergeLines() {}\n',
        ),
        'lib/other.dart': utf8.encode('class Other {}\n'),
      },
      repo: 'me/app',
      commit: commit,
    );
    m.change = change;
    return m;
  }

  RepoMapChange change({
    String from = 'abc1234',
    List<String> changed = const [],
    int? count,
  }) => RepoMapChange(
    from: from,
    added: const [],
    removed: const [],
    changed: changed,
    addedCount: 0,
    removedCount: 0,
    changedCount: count ?? changed.length,
  );

  group('FactCitation', () {
    test('parses code and note citations and round-trips them', () {
      for (final text in [
        'me/app:lib/sync.dart',
        'me/app:lib/sync.dart#SyncMerge',
        'me/app@abc1234:lib/sync.dart#mergeLines',
        'note:20261213-agent-memory',
      ]) {
        expect('${FactCitation.parse(text)}', text);
      }
      final cite = FactCitation.parse('me/app@ABC1234:lib/a b.dart#X')!;
      expect(cite.commit, 'abc1234');
      expect(cite.path, 'lib/a b.dart');
    });

    test('refuses other shapes and escaping paths', () {
      for (final text in [
        'lib/sync.dart',
        'me/app',
        'me/app:/etc/passwd',
        'me/app:lib/../../x',
        'note:',
        'note:two words',
      ]) {
        expect(FactCitation.parse(text), isNull, reason: text);
      }
    });

    test('pinned adds the map commit only when missing', () {
      expect(
        '${FactCitation.parse('me/app:lib/sync.dart')!.pinned('feedbeef00')}',
        'me/app@feedbeef00:lib/sync.dart',
      );
      expect(
        '${FactCitation.parse('me/app@abc1234:lib/sync.dart')!.pinned('feedbeef00')}',
        'me/app@abc1234:lib/sync.dart',
      );
    });
  });

  group('checkCodeCitation', () {
    FactCheck check(String text, RepoMap? m) =>
        checkCodeCitation(FactCitation.parse(text)!, m);

    test('ok at the same commit, broken when file or declaration is gone', () {
      final m = map();
      expect(check('me/app@feedbeef:lib/sync.dart#SyncMerge', m), FactCheck.ok);
      expect(check('me/app:lib/sync.dart#mergeLines', m), FactCheck.ok);
      expect(check('me/app:lib/gone.dart', m), FactCheck.broken);
      expect(check('me/app:lib/sync.dart#Gone', m), FactCheck.broken);
      expect(check('me/app:lib/sync.dart', null), FactCheck.unknown);
    });

    test(
      'a newer map is ok only when its change proves the file unchanged',
      () {
        const cite = 'me/app@abc1234:lib/sync.dart';
        expect(check(cite, map()), FactCheck.changed);
        expect(check(cite, map(change: change())), FactCheck.ok);
        expect(
          check(cite, map(change: change(changed: ['lib/sync.dart']))),
          FactCheck.changed,
        );
        expect(
          check(cite, map(change: change(from: '9999999'))),
          FactCheck.changed,
        );
        // A capped change list cannot prove a file unchanged.
        expect(
          check(cite, map(change: change(changed: ['x'], count: 400))),
          FactCheck.changed,
        );
      },
    );
  });

  group('verifyFact', () {
    final now = DateTime.utc(2026, 12, 13);
    AgentFact fact(List<String> cites, {String? recorded}) =>
        AgentFact.fromRecord(
          id: 'fact-1',
          path: 'notes/records/fact/fact-1.typ',
          title: 'Merges keep deletions',
          properties: {
            'statement': 'Line merge keeps deletions',
            'status': 'accepted',
            'cites': cites,
            'recorded_at': recorded ?? '2026-12-10T00:00:00Z',
          },
        );
    FactVerdict verify(AgentFact f, {DateTime? seen}) => verifyFact(
      f,
      maps: {'me/app': map()},
      noteExists: (id) => id == 'n1',
      seen: seen,
      now: now,
    );

    test('labels by the worst citation', () {
      expect(verify(fact(['me/app:lib/sync.dart', 'note:n1'])).label, 'ok');
      expect(
        verify(fact(['me/app:lib/sync.dart', 'note:missing'])).label,
        'broken',
      );
      expect(verify(fact(['me/app@abc1234:lib/sync.dart'])).label, 'changed');
      expect(verify(fact(['other/repo:x.dart'])).label, 'unchecked');
      expect(verify(fact([])).label, 'unchecked');
      expect(verify(fact(['not a citation'])).label, 'broken');
    });

    test('stale after 28 days without a check, refreshed by seen', () {
      final old = fact([
        'me/app:lib/sync.dart',
      ], recorded: '2026-10-01T00:00:00Z');
      expect(verify(old).stale, true);
      expect(verify(old).tag, 'stale');
      expect(verify(old, seen: DateTime.utc(2026, 12, 1)).stale, false);
    });

    test('matches needs every query word', () {
      final f = fact(['me/app:lib/sync.dart#SyncMerge']);
      expect(f.matches(''), true);
      expect(f.matches('merge DELETIONS'), true);
      expect(f.matches('syncmerge'), true);
      expect(f.matches('merge photos'), false);
      expect(f.repos, {'me/app'});
    });
  });

  test('newFactId is a valid record id of at most 80 characters', () {
    final id = newFactId(
      'Line merge keeps deletions, and a very long tail ' * 4,
      DateTime.utc(2026, 12, 13, 9, 5, 7),
    );
    expect(id, startsWith('fact-20261213-090507-line-merge-keeps-deletions'));
    expect(id.length, lessThanOrEqualTo(80));
    expect(RegExp(r'^[a-z0-9][a-z0-9._-]{0,79}$').hasMatch(id), true);
    expect(id, isNot(endsWith('-')));
    expect(newFactId('!!!', DateTime.utc(2026)), 'fact-20260101-000000');
  });
}
