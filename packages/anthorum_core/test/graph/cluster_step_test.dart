import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef _note(String id, List<String> tags) => NoteRef(
  id: id,
  path: '$id.typ',
  title: id,
  outgoingLinks: const [],
  tags: tags,
);

VaultIndex _index({required bool renamed}) => VaultIndex(
  notesByPath: {
    for (var i = 1; i <= 9; i++)
      'a$i.typ': _note(
        'a$i',
        renamed ? ['agents', 'ai', 'llm'] : ['ai', 'llm'],
      ),
    for (var i = 1; i <= 6; i++) 'c$i.typ': _note('c$i', ['cooking', 'food']),
    if (renamed)
      for (var i = 7; i <= 9; i++) 'x$i.typ': _note('x$i', ['agents']),
  },
  backlinksByTarget: const {},
);

void main() {
  test(
    'writes a dated history snapshot matching the current snapshot',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'anthorum_cluster_step_',
      );
      addTearDown(() => root.delete(recursive: true));
      final storage = LocalVaultStorage(root);

      await runClusterStep(
        storage,
        _index(renamed: false),
        now: DateTime.utc(2026, 1, 2, 15),
      );

      final snapshot = await storage.readText('_system/clusters/snapshot.json');
      final historyPath = '_system/clusters/history/2026-01-02.json';
      expect(await storage.exists(historyPath), isTrue);
      expect(await storage.readText(historyPath), snapshot);
    },
  );

  test(
    'replaces the dated history snapshot on a second same-day run',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'anthorum_cluster_step_',
      );
      addTearDown(() => root.delete(recursive: true));
      final storage = LocalVaultStorage(root);
      const historyDirectory = '_system/clusters/history';

      await runClusterStep(
        storage,
        _index(renamed: false),
        now: DateTime.utc(2026, 1, 2, 15),
      );
      await runClusterStep(
        storage,
        _index(renamed: true),
        now: DateTime.utc(2026, 1, 2, 23, 59),
      );

      final historyFiles = (await storage.list(path: historyDirectory))
          .where((entry) => !entry.isDirectory)
          .map((entry) => entry.path)
          .where((path) => path.endsWith('.json'))
          .toList();
      expect(historyFiles, hasLength(1));
      expect(historyFiles.single, '$historyDirectory/2026-01-02.json');
      expect(
        await storage.readText(historyFiles.single),
        await storage.readText('_system/clusters/snapshot.json'),
      );
    },
  );

  test('names history files with the UTC date', () async {
    final root = await Directory.systemTemp.createTemp(
      'anthorum_cluster_step_',
    );
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);

    await runClusterStep(
      storage,
      _index(renamed: false),
      now: DateTime.utc(2026, 1, 2, 23, 59),
    );
    await runClusterStep(
      storage,
      _index(renamed: false),
      now: DateTime.utc(2026, 1, 3, 0, 1),
    );

    expect(
      await storage.exists('_system/clusters/history/2026-01-02.json'),
      isTrue,
    );
    expect(
      await storage.exists('_system/clusters/history/2026-01-03.json'),
      isTrue,
    );
  });

  test('keeps only the 60 newest dated history snapshots', () async {
    final root = await Directory.systemTemp.createTemp(
      'anthorum_cluster_step_',
    );
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    const historyDirectory = '_system/clusters/history';
    await storage.createDirectory(historyDirectory);
    await storage.writeText('$historyDirectory/notes.txt', 'keep');
    await storage.writeText('$historyDirectory/2026-1-1.json', 'keep');

    for (var day = 0; day < 61; day++) {
      await runClusterStep(
        storage,
        _index(renamed: false),
        now: DateTime.utc(2026, 1, 1).add(Duration(days: day)),
      );
    }

    final entries = await storage.list(path: historyDirectory);
    final datedFiles = entries
        .where(
          (entry) =>
              !entry.isDirectory &&
              RegExp(
                r'^\d{4}-\d{2}-\d{2}\.json$',
              ).hasMatch(entry.path.split('/').last),
        )
        .toList();
    expect(datedFiles, hasLength(60));
    expect(await storage.exists('$historyDirectory/2026-01-01.json'), isFalse);
    expect(await storage.exists('$historyDirectory/notes.txt'), isTrue);
    expect(await storage.exists('$historyDirectory/2026-1-1.json'), isTrue);
  });

  test('writes history when the history directory does not exist', () async {
    final root = await Directory.systemTemp.createTemp(
      'anthorum_cluster_step_',
    );
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);

    await runClusterStep(
      storage,
      _index(renamed: false),
      now: DateTime.utc(2026, 1, 2, 15),
    );

    expect(
      await storage.exists('_system/clusters/history/2026-01-02.json'),
      isTrue,
    );
  });

  test('applies accepted changes and omits rejected proposals', () async {
    final root = await Directory.systemTemp.createTemp(
      'anthorum_cluster_step_',
    );
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await runClusterStep(
      storage,
      _index(renamed: false),
      now: DateTime.utc(2026),
    );
    await runClusterStep(
      storage,
      _index(renamed: true),
      now: DateTime.utc(2026, 1, 2),
    );
    var snapshot =
        jsonDecode(await storage.readText('_system/clusters/snapshot.json'))
            as Map;
    expect((snapshot['clusters'] as Map).containsKey('ai'), isTrue);
    expect(
      (jsonDecode(await storage.readText('_system/clusters/proposals.json'))
          as Map)['changes'],
      hasLength(1),
    );

    await storage.writeText(
      '_system/decisions/accepted.jsonl',
      jsonEncode({
        'at': '2026-01-02T10:00:00Z',
        'device': 't',
        'item': 'rename:ai->agents',
        'source': 'clusters',
        'action': 'accepted',
        'target': 'rename:ai->agents',
      }),
    );
    await runClusterStep(
      storage,
      _index(renamed: true),
      now: DateTime.utc(2026, 1, 3),
    );
    snapshot =
        jsonDecode(await storage.readText('_system/clusters/snapshot.json'))
            as Map;
    expect((snapshot['clusters'] as Map).containsKey('agents'), isTrue);

    await storage.writeText(
      '_system/clusters/snapshot.json',
      jsonEncode({
        'schema': 1,
        'generated_at': '2026-01-01T00:00:00Z',
        'grouping': kClusterGrouping,
        'clusters': {
          'ai': ['ai', 'llm'],
          'cooking': ['cooking', 'food'],
        },
      }),
    );
    await storage.writeText(
      '_system/decisions/accepted.jsonl',
      jsonEncode({
        'at': '2026-01-02T10:00:00Z',
        'device': 't',
        'item': 'rename:ai->agents',
        'source': 'clusters',
        'action': 'rejected',
        'target': 'rename:ai->agents',
      }),
    );
    await runClusterStep(
      storage,
      _index(renamed: true),
      now: DateTime.utc(2026, 1, 4),
    );
    snapshot =
        jsonDecode(await storage.readText('_system/clusters/snapshot.json'))
            as Map;
    expect((snapshot['clusters'] as Map).containsKey('ai'), isTrue);
    expect(
      (jsonDecode(await storage.readText('_system/clusters/proposals.json'))
          as Map)['changes'],
      isEmpty,
    );
  });

  test('drops a previous label for a tag no longer in any cluster', () async {
    final root = await Directory.systemTemp.createTemp(
      'anthorum_cluster_step_',
    );
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText(
      '_system/clusters/snapshot.json',
      jsonEncode({
        'schema': 1,
        'generated_at': '2026-01-01T00:00:00Z',
        'grouping': kClusterGrouping,
        'clusters': {
          'journal': ['journal', 'ai', 'llm'],
        },
      }),
    );
    await runClusterStep(
      storage,
      _index(renamed: false),
      now: DateTime.utc(2026, 1, 2),
    );
    final snapshot =
        jsonDecode(await storage.readText('_system/clusters/snapshot.json'))
            as Map;
    expect((snapshot['clusters'] as Map).containsKey('journal'), isFalse);
    expect(
      (snapshot['clusters'] as Map).values.any(
        (members) => members.contains('ai') && members.contains('llm'),
      ),
      isTrue,
    );
  });

  group('cards only for real topic changes', () {
    // ai+llm on 9 notes; unsloth on 5 of them, so it joins the ai topic.
    final joined = VaultIndex(
      notesByPath: {
        for (var i = 1; i <= 9; i++)
          'a$i.typ': _note('a$i', ['ai', 'llm', if (i <= 5) 'unsloth']),
        for (var i = 1; i <= 6; i++)
          'c$i.typ': _note('c$i', ['cooking', 'food']),
      },
      backlinksByTarget: const {},
    );

    Future<LocalVaultStorage> withSnapshot(String? grouping) async {
      final root = await Directory.systemTemp.createTemp(
        'anthorum_cluster_step_',
      );
      addTearDown(() => root.delete(recursive: true));
      final storage = LocalVaultStorage(root);
      await storage.writeText(
        '_system/clusters/snapshot.json',
        jsonEncode({
          'schema': 1,
          'generated_at': '2026-01-01T00:00:00Z',
          'grouping': ?grouping,
          'clusters': {
            'ai': ['ai', 'llm'],
            'cooking': ['cooking', 'food'],
            'unsloth': ['unsloth'],
          },
        }),
      );
      return storage;
    }

    Future<Map> clusters(VaultStorage storage) async =>
        (jsonDecode(await storage.readText('_system/clusters/snapshot.json'))
                as Map)['clusters']
            as Map;
    Future<List> proposals(VaultStorage storage) async =>
        (jsonDecode(await storage.readText('_system/clusters/proposals.json'))
                as Map)['changes']
            as List;

    test('one tag joining a topic is applied without a card', () async {
      final storage = await withSnapshot(kClusterGrouping);
      await runClusterStep(storage, joined, now: DateTime.utc(2026, 1, 2));
      expect(
        (await proposals(storage)).where((c) => c['kind'] == 'merge'),
        isEmpty,
      );
      expect((await clusters(storage))['ai'], ['ai', 'llm', 'unsloth']);
    });

    test('two real topics joining still ask', () {
      final change = const ClusterChange('merge', ['ai', 'ml'], ['ai']);
      expect(
        isTopicChange(
          change,
          {
            'ai': {'ai', 'llm'},
            'ml': {'ml', 'torch'},
          },
          {
            'ai': {'ai', 'llm', 'ml', 'torch'},
          },
        ),
        isTrue,
      );
      expect(
        isTopicChange(
          const ClusterChange('merge', ['chat', 'thesis'], ['chat']),
          {
            'chat': {'chat'},
            'thesis': {'thesis'},
          },
          {
            'chat': {'chat', 'thesis'},
          },
        ),
        isFalse,
      );
    });

    test(
      'a snapshot from an older grouping rule starts over quietly',
      () async {
        final storage = await withSnapshot(null);
        await runClusterStep(storage, joined, now: DateTime.utc(2026, 1, 2));
        expect(
          (await proposals(storage)).where(
            (c) => const {'merge', 'split', 'rename'}.contains(c['kind']),
          ),
          isEmpty,
        );
        final snapshot =
            jsonDecode(await storage.readText('_system/clusters/snapshot.json'))
                as Map;
        expect(snapshot['grouping'], kClusterGrouping);
      },
    );
  });

  group('a group that splits', () {
    // One topic of five tags is now two; the smaller is led by its old label.
    final split = VaultIndex(
      notesByPath: {
        for (var i = 1; i <= 9; i++)
          'b$i.typ': _note('b$i', ['bread', 'oven', 'yeast']),
        for (var i = 1; i <= 6; i++) 'a$i.typ': _note('a$i', ['art', 'paint']),
      },
      backlinksByTarget: const {},
    );
    late LocalVaultStorage storage;

    setUp(() async {
      final root = await Directory.systemTemp.createTemp('cluster_split_');
      addTearDown(() => root.delete(recursive: true));
      storage = LocalVaultStorage(root);
      await storage.writeText(
        clusterSnapshotPath,
        jsonEncode({
          'schema': 1,
          'generated_at': '2026-01-01T00:00:00Z',
          'grouping': kClusterGrouping,
          'clusters': {
            'art': ['art', 'paint', 'bread', 'oven', 'yeast'],
          },
        }),
      );
      await storage.writeText(
        clusterNamesPath,
        '{"schema":1,"names":{"art":"Weekend","other":"Other"}}',
      );
    });

    Future<Map> clusters() async =>
        (jsonDecode(await storage.readText(clusterSnapshotPath))
                as Map)['clusters']
            as Map;
    Future<Map> names() async =>
        (jsonDecode(await storage.readText(clusterNamesPath)) as Map)['names']
            as Map;
    Future<void> accept(List<String> changes) => storage.writeText(
      '_system/decisions/accepted.jsonl',
      [
        for (final change in changes)
          '${jsonEncode({'at': '2026-01-02T10:00:00Z', 'device': 't', 'item': change, 'source': 'clusters', 'action': 'accepted', 'target': change})}\n',
      ].join(),
    );
    Future<void> step() =>
        runClusterStep(storage, split, now: DateTime.utc(2026, 1, 3));

    for (final accepted in [
      ['split:art->art+bread'],
      ['split:art->art+bread', 'rename:art->bread'],
    ]) {
      test('keeps both parts after $accepted', () async {
        await accept(accepted);
        await step();
        expect(await clusters(), {
          'art': ['art', 'paint'],
          'bread': ['bread', 'oven', 'yeast'],
        });
        // The name goes with the larger part, as the group does.
        expect(await names(), {'bread': 'Weekend', 'other': 'Other'});
      });
    }

    test('stays as it was while nobody decided', () async {
      await step();
      expect((await clusters()).keys, ['art']);
      expect(await names(), {'art': 'Weekend', 'other': 'Other'});
    });

    test('a damaged list of names stays as it is', () async {
      await storage.writeText(clusterNamesPath, '{"sch');
      await accept(['split:art->art+bread']);
      await step();
      expect(await storage.readText(clusterNamesPath), '{"sch');
    });
  });

  for (final broken in [
    '[]',
    '{"schema":1,"clusters":{"a":"b"}}',
    '{"schema":1,"clusters":[]}',
    '{"sch',
  ]) {
    test('a snapshot like $broken is made again', () async {
      final root = await Directory.systemTemp.createTemp('cluster_broken_');
      addTearDown(() => root.delete(recursive: true));
      final storage = LocalVaultStorage(root);
      await storage.writeText('_system/clusters/snapshot.json', broken);
      final result = await runClusterStep(
        storage,
        _index(renamed: false),
        now: DateTime.utc(2026, 1, 2),
      );
      expect(result.clusterCount, isPositive);
      expect(
        jsonDecode(await storage.readText('_system/clusters/snapshot.json')),
        containsPair('schema', 1),
      );
    });
  }
}
