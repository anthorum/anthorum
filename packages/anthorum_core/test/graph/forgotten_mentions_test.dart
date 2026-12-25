import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  test('a forgotten or taken-out link is no mention (51a.2)', () async {
    final root = await Directory.systemTemp.createTemp('forgotten_mentions_');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    NoteRef note(String id) => NoteRef(
      id: id,
      path: 'notes/$id.typ',
      title: id,
      outgoingLinks: const [],
    );
    final index = VaultIndex(
      notesByPath: {
        for (final id in ['day', 'ann', 'bo', 'cy', 'di'])
          'notes/$id.typ': note(id),
      },
      backlinksByTarget: const {},
      tasks: const [],
    );
    String row(String entity, String decision, int hour) => jsonEncode({
      'at': '2026-12-01T0$hour:00:00Z',
      'decision': decision,
      'surface': entity,
      'entity': entity,
      'note': 'notes/day.typ',
    });
    await storage.createDirectory(enrichFeedbackDir);
    await storage.writeText(
      '$enrichFeedbackDir/device.jsonl',
      [
        for (final id in ['ann', 'bo', 'cy', 'di']) row(id, 'accept', 1),
        row('ann', enrichForgotten, 2),
        row('bo', enrichRemoved, 2),
        row('cy', enrichIgnored, 2),
      ].join('\n'),
    );
    final claims = await allClaims(storage, index);
    expect(
      [
        for (final claim in claims)
          if (claim.r == 'mentions') claim.o,
      ],
      ['cy', 'di'],
    );
  });
}
