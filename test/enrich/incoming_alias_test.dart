import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/review_queue.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

void main() {
  test('an alias keeps its kind, found tags are no question', () async {
    final dir = await Directory.systemTemp.createTemp('w67-incoming');
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    await storage.writeText(
      '_system/enrich/audio/a.json',
      '{"note":"notes/a.typ","items":['
          '{"id":"audio:t1","text":"Ligar ao Teo","kind":"task"},'
          '{"id":"audio-alias:a1","kind":"alias","text":"Milo about FlowGroove"},'
          '{"id":"audio-tags:g1","kind":"tags","text":"flowgroove, pt"}'
          ']}',
    );
    final rows = await loadAudioProposals(storage, []);
    expect(rows.map((r) => r.kind).toList(), ['task', 'alias']);
    expect(rows[1].text, 'Milo about FlowGroove');
    expect(rows[1].note, 'notes/a.typ');
  });

  test('a rejected alias proposal is hidden by its decision', () async {
    final dir = await Directory.systemTemp.createTemp('w67-incoming-decided');
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    await storage.writeText(
      '_system/enrich/audio/a.json',
      '{"note":"notes/a.typ","items":[{"id":"audio-alias:a1","kind":"alias","text":"X"}]}',
    );
    final rows = await loadAudioProposals(storage, [
      Decision(
        at: 'now',
        device: 'd',
        item: 'audio-alias:a1',
        source: 'audio',
        action: 'rejected',
      ),
    ]);
    expect(rows, isEmpty);
  });
}
