import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/cli.dart';

const _from = '2026-01-01';
const _to = '2026-01-02';

String _expected(List<ClusterChange> changes) {
  if (changes.isEmpty) return 'no changes';
  return changes
      .map((change) {
        final from = change.from.join('+');
        final to = change.to.join('+');
        return switch (change.kind) {
          'new' => 'appeared $to',
          'gone' => 'gone $from',
          'rename' => 'renamed $from -> $to',
          'merge' => 'merged $from -> $to',
          'split' => 'split $from -> $to',
          _ => fail('Unexpected change kind: ${change.kind}'),
        };
      })
      .join('\n');
}

void main() {
  late Directory vault;
  late LocalVaultStorage storage;

  setUp(() async {
    vault = await Directory.systemTemp.createTemp('tylog-cluster-diff-');
    storage = LocalVaultStorage(vault);
  });

  tearDown(() async {
    if (await vault.exists()) await vault.delete(recursive: true);
  });

  Future<void> snapshots(
    Map<String, Set<String>> previous,
    Map<String, Set<String>> next,
  ) async {
    await storage.writeText(
      '_system/clusters/history/$_from.json',
      jsonEncode(
        ClusterSnapshot(
          generatedAt: '${_from}T00:00:00Z',
          clusters: previous,
        ).toJson(),
      ),
    );
    await storage.writeText(
      '_system/clusters/history/$_to.json',
      jsonEncode(
        ClusterSnapshot(
          generatedAt: '${_to}T00:00:00Z',
          clusters: next,
        ).toJson(),
      ),
    );
  }

  Future<void> expectFixture(
    Map<String, Set<String>> previous,
    Map<String, Set<String>> next,
  ) async {
    await snapshots(previous, next);
    final changes = matchClusters(previous, next).changes;
    expect(await clusterDiffReport(storage, _from, _to), _expected(changes));
  }

  group('clusterDiffReport', () {
    test(
      'rename',
      () => expectFixture(
        {
          'A': {'1', '2'},
        },
        {
          'B': {'1', '2'},
        },
      ),
    );

    test(
      'merge',
      () => expectFixture(
        {
          'A': {'1'},
          'B': {'2'},
        },
        {
          'C': {'1', '2'},
        },
      ),
    );

    test(
      'split',
      () => expectFixture(
        {
          'A': {'1', '2', '3', '4'},
        },
        {
          'B': {'1', '2'},
          'C': {'3', '4'},
        },
      ),
    );

    test(
      'new',
      () => expectFixture(
        {
          'A': {'1'},
        },
        {
          'A': {'1'},
          'Z': {'7'},
        },
      ),
    );

    test(
      'gone',
      () => expectFixture(
        {
          'A': {'1'},
          'X': {'9'},
        },
        {
          'A': {'1'},
        },
      ),
    );

    test('identical snapshots say no changes', () async {
      final same = {
        'A': {'1', '2'},
        'B': {'3'},
      };
      await snapshots(same, same);
      expect(await clusterDiffReport(storage, _from, _to), 'no changes');
    });

    test('missing from date reports the date', () async {
      await storage.writeText(
        '_system/clusters/history/$_to.json',
        jsonEncode(
          ClusterSnapshot(
            generatedAt: '${_to}T00:00:00Z',
            clusters: {},
          ).toJson(),
        ),
      );
      await expectLater(
        clusterDiffReport(storage, _from, _to),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            contains(_from),
          ),
        ),
      );
    });

    test('missing to date reports the date', () async {
      await storage.writeText(
        '_system/clusters/history/$_from.json',
        jsonEncode(
          ClusterSnapshot(
            generatedAt: '${_from}T00:00:00Z',
            clusters: {},
          ).toJson(),
        ),
      );
      await expectLater(
        clusterDiffReport(storage, _from, _to),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            contains(_to),
          ),
        ),
      );
    });
  });

  group('cluster-diff CLI', () {
    Future<ProcessResult> run(List<String> args) => Process.run(
      Platform.resolvedExecutable,
      [cliFile, 'cluster-diff', ...args],
      workingDirectory: Directory.current.path,
    );

    test('prints the report and exits 0', () async {
      final previous = {
        'A': {'1'},
      };
      final next = {
        'A': {'1'},
        'Z': {'7'},
      };
      await snapshots(previous, next);
      final result = await run([
        '--vault',
        vault.path,
        '--from',
        _from,
        '--to',
        _to,
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(
        result.stdout,
        contains(_expected(matchClusters(previous, next).changes)),
      );
    });

    test('missing date file exits 1 and reports the date in stderr', () async {
      await storage.writeText(
        '_system/clusters/history/$_from.json',
        jsonEncode(
          ClusterSnapshot(
            generatedAt: '${_from}T00:00:00Z',
            clusters: {},
          ).toJson(),
        ),
      );
      final result = await run([
        '--vault',
        vault.path,
        '--from',
        _from,
        '--to',
        _to,
      ]);
      expect(result.exitCode, 1);
      expect(result.stderr, contains(_to));
    });

    test('missing --to exits with usage code 64', () async {
      final result = await run(['--vault', vault.path, '--from', _from]);
      expect(result.exitCode, 64);
    });
  });
}
