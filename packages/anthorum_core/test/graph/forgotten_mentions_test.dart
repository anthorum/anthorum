import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  test(
    'a forgotten link, or one no longer in its note, is no mention (51a.2)',
    () async {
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
      String row(
        String entity,
        String decision,
        int hour, {
        bool linked = false,
      }) => jsonEncode({
        'at': '2026-12-01T0$hour:00:00Z',
        'decision': decision,
        'surface': entity,
        'entity': entity,
        'note': 'notes/day.typ',
        if (linked) 'linked': true,
      });
      await storage.createDirectory(enrichFeedbackDir);
      await storage.writeText(
        '$enrichFeedbackDir/device.jsonl',
        [
          for (final id in ['ann', 'cy', 'di']) row(id, 'accept', 1),
          row('ann', enrichForgotten, 2),
          // Written into the page, and since taken out by hand.
          row('bo', 'accept', 1, linked: true),
          // Rows that 0.51.0 wrote and nothing reads any more.
          row('di', 'removed', 2),
          row('cy', 'ignored', 2),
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
    },
  );
}
