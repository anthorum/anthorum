import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  late LocalVaultStorage storage;
  const day = 'daily/2026/01/2026-01-05.typ';
  setUp(() async {
    root = await Directory.systemTemp.createTemp('proposal-origin-');
    storage = LocalVaultStorage(root);
    await storage.createDirectory('_system/settings');
  });
  tearDown(() => root.delete(recursive: true));

  test('only the owner\'s own devices may be accepted without asking', () {
    expect(
      [
        deviceOrigin,
        pairedOrigin,
        shareOrigin,
        packOrigin,
        feedOrigin,
        agentOrigin,
        unknownOrigin,
        'something-new',
      ].where(mayAcceptAutomatically),
      [deviceOrigin, pairedOrigin],
    );
  });

  test('own text: this device or a paired one', () async {
    expect(await proposalOrigin(storage, day), deviceOrigin);
    expect(
      await proposalOrigin(storage, day, madeOn: 'a', host: 'a'),
      deviceOrigin,
    );
    expect(
      await proposalOrigin(storage, day, madeOn: 'a', host: 'b'),
      pairedOrigin,
    );
  });

  test('text of others is theirs, whichever device read it', () async {
    expect(
      await proposalOrigin(storage, 'notes/reviews/from-ana-x/r.typ'),
      shareOrigin,
    );
    expect(await proposalOrigin(storage, 'ext/ideas/a.typ'), packOrigin);
    await storage.writeText(
      mountsSettingsPath,
      encodeMounts([
        Mount(
          id: 'news',
          name: 'News',
          push: false,
          source: MountSource(
            kind: 'folder',
            path: '/x',
            extra: {'botVault': true},
          ),
        ),
      ]),
    );
    expect(await proposalOrigin(storage, 'ext/news/items/a.typ'), feedOrigin);
    await storage.writeText('_system/share.json', '{}');
    expect(
      await proposalOrigin(storage, day, madeOn: 'a', host: 'a'),
      shareOrigin,
    );
    expect(await proposalOrigin(storage, 'mine/a.typ'), deviceOrigin);
    await storage.writeText('_system/group.json', '{}');
    expect(await proposalOrigin(storage, 'mine/a.typ'), shareOrigin);
  });

  test('a decision keeps its origin through the log', () async {
    Decision decision(String source, String item, [String? target]) => Decision(
      at: '2026-01-05',
      device: 'mac',
      item: item,
      source: source,
      action: 'accepted',
      target: target,
    );
    final rows = [
      await withDecisionOrigin(storage, decision('agent-edit', 'p1', day)),
      await withDecisionOrigin(storage, decision('fill', 'f1', day)),
      await withDecisionOrigin(storage, decision('audio', 'a1', 'ext/x/a.typ')),
    ];
    expect(Decision.parseLog(encodeDecisions(rows)).map((r) => r.origin), [
      agentOrigin,
      deviceOrigin,
      packOrigin,
    ]);
    expect(
      jsonDecode(encodeDecisions([decision('fill', 'f')])),
      isNot(contains('origin')),
    );
  });
}
