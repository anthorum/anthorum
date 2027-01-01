import 'dart:convert';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  RepoMap map(String body, {String commit = 'feedbeef00'}) => buildRepoMap(
    {
      'lib/sync.dart': utf8.encode(
        'class SyncMerge {}\nint retries() => $body;\n',
      ),
      'lib/other.dart': utf8.encode('class Other {}\n'),
    },
    repo: 'me/app',
    commit: commit,
  );

  test('a decision made before a repository moved still concerns it', () {
    AgentFact about(List<String> repos) => AgentFact(
      id: 'f',
      path: 'notes/f.typ',
      statement: 'Checks run side by side.',
      cites: [
        for (final repo in repos)
          FactCitation.code(repo: repo, path: 'lib/a.dart'),
      ],
    );
    final old = about(['berlogabob/TypstSeq']);
    expect(old.concerns('anthorum/anthorum'), isTrue);
    expect(old.concerns('berlogabob/typstseq'), isTrue);
    expect(
      about(['anthorum/anthorum']).concerns('berlogabob/typstseq'),
      isTrue,
    );
    expect(about(['me/other']).concerns('anthorum/anthorum'), isFalse);
    expect(about([]).concerns('me/other'), isTrue);
  });

  group('repo map content hash (rules 3)', () {
    test('a body edit with the same lines and names counts as changed', () {
      final before = map('3'), after = map('0', commit: 'cafe000000');
      final file = before.files.firstWhere((f) => f.path == 'lib/sync.dart');
      expect(file.sha, hasLength(16));
      expect(
        RepoMap.decode(before.encode()).files.first.sha,
        before.files.first.sha,
      );
      final change = diffRepoMaps(before, after);
      expect(change.changed, ['lib/sync.dart']);
      expect(change.changedCount, 1);
    });

    test('maps without hashes still compare by lines, names and imports', () {
      RepoMap old(String body) {
        final json = jsonDecode(map(body).encode()) as Map<String, dynamic>;
        for (final f in json['files'] as List) {
          (f as Map).remove('sha');
        }
        return RepoMap.decode(jsonEncode(json));
      }

      expect(diffRepoMaps(old('3'), old('0')).changedCount, 0);
    });
  });

  group('FactCitation', () {
    test('parses code and note citations and round-trips them', () {
      for (final text in [
        'me/app:lib/sync.dart',
        'me/app:lib/sync.dart#SyncMerge',
        'me/app@abc1234:lib/sync.dart#retries',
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
  });

  group('checkCodeCitation', () {
    final cite = FactCitation.parse('me/app@feedbeef00:lib/sync.dart#retries')!;
    final sha = map('3').files.firstWhere((f) => f.path == 'lib/sync.dart').sha;

    test('same only when the cited file is byte-identical', () {
      expect(checkCodeCitation(cite, map('3'), sha: sha), FactCheck.same);
      expect(
        checkCodeCitation(cite, map('3', commit: 'cafe000000'), sha: sha),
        FactCheck.same,
      );
      expect(
        checkCodeCitation(cite, map('0', commit: 'cafe000000'), sha: sha),
        FactCheck.changed,
      );
    });

    test('without a hash, only the same commit counts as same', () {
      expect(checkCodeCitation(cite, map('3')), FactCheck.same);
      expect(
        checkCodeCitation(cite, map('3', commit: 'cafe000000')),
        FactCheck.changed,
      );
    });

    test('missing file or declaration; unknown without a map', () {
      expect(
        checkCodeCitation(
          FactCitation.parse('me/app:lib/gone.dart')!,
          map('3'),
        ),
        FactCheck.missing,
      );
      expect(
        checkCodeCitation(
          FactCitation.parse('me/app:lib/sync.dart#Gone')!,
          map('3'),
        ),
        FactCheck.missing,
      );
      expect(checkCodeCitation(cite, null), FactCheck.unknown);
    });
  });

  group('decisions', () {
    AgentFact fact({String statement = 'Retries stay at 3', String? sha}) =>
        AgentFact.fromRecord(
          id: 'fact-1',
          path: 'notes/records/fact/fact-1.typ',
          title: statement,
          properties: {
            'statement': statement,
            'reason': 'The server rate-limits',
            'status': 'accepted',
            'cites': ['me/app@feedbeef00:lib/sync.dart#retries', 'note:n1'],
            'cite_shas': [sha ?? '0123456789abcdef', ''],
          },
        );
    FactDecision row(AgentFact f, String decision) =>
        FactDecision(f.id, decision, f.contentHash, '2026-12-13T00:00:00Z');

    test('a status property on the record is never read', () {
      expect(factStatus(fact(), const []), 'proposed');
    });

    test('accepted only for the exact content that was decided', () {
      final f = fact();
      expect(factStatus(f, [row(f, 'accepted')]), 'accepted');
      expect(
        factStatus(fact(statement: 'Retries 0'), [row(f, 'accepted')]),
        'edited',
      );
      expect(
        factStatus(fact(sha: 'ffffffffffffffff'), [row(f, 'accepted')]),
        'edited',
      );
      expect(
        factStatus(f, [row(f, 'accepted'), row(f, 'retracted')]),
        'retracted',
      );
    });

    test('decision rows round-trip; bad lines are skipped', () {
      final f = fact();
      final text = [
        jsonEncode(row(f, 'accepted').toJson()),
        'not json',
        jsonEncode({'fact': 'x', 'decision': 'maybe', 'hash': 'h', 'at': 't'}),
      ].join('\n');
      final rows = parseFactDecisions(text);
      expect(rows, hasLength(1));
      expect(rows.single.hash, f.contentHash);
      expect(row(f, 'accepted').toJson()['by'], 'human');
    });
  });

  group('verifyFact', () {
    AgentFact fact(List<String> cites, [List<String> shas = const []]) =>
        AgentFact.fromRecord(
          id: 'fact-1',
          path: 'notes/records/fact/fact-1.typ',
          title: 'Retries stay at 3',
          properties: {'cites': cites, 'cite_shas': shas},
        );
    FactVerdict verify(AgentFact f, RepoMap m) =>
        verifyFact(f, maps: {'me/app': m}, passages: {'n1': {}});
    final sha = map(
      '3',
    ).files.firstWhere((f) => f.path == 'lib/sync.dart').sha!;

    test('labels by the worst citation; age plays no part', () {
      final cites = ['me/app@feedbeef00:lib/sync.dart#retries', 'note:n1'];
      expect(verify(fact(cites, [sha, '']), map('3')).label, 'same');
      expect(
        verify(fact(cites, [sha, '']), map('0', commit: 'cafe000000')).label,
        'changed',
      );
      expect(verify(fact(['note:missing']), map('3')).label, 'missing');
      expect(verify(fact(['other/repo:x.dart']), map('3')).label, 'unchecked');
      expect(verify(fact([]), map('3')).label, 'unchecked');
      expect(verify(fact(['not a citation']), map('3')).label, 'missing');
    });

    test('matches needs one content word; matchScore counts them', () {
      final f = fact(['me/app:lib/sync.dart#SyncMerge']);
      expect(f.matches(''), true);
      expect(f.matches('retries'), true);
      expect(f.matches('syncmerge'), true);
      expect(f.matches('retries photos'), true);
      expect(f.matches('photos'), false);
      expect(f.matches('the of'), true);
      expect(f.matchScore('retries photos'), 1);
      expect(f.matchScore('retries syncmerge photos'), 2);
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
