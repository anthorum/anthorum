import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  late Directory root;
  late LocalVaultStorage storage;
  late VaultIndex index;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('load-link-statuses-');
    addTearDown(() => root.delete(recursive: true));
    storage = LocalVaultStorage(root);
    final notes = [
      NoteRef(
        id: 'a1',
        path: 'daily/a.typ',
        title: 'A',
        kind: 'daily',
        outgoingLinks: const ['Berta', 'Carl', 'Nobody'],
      ),
      NoteRef(
        id: 'b1',
        path: 'people/berta.typ',
        title: 'Berta',
        outgoingLinks: const [],
      ),
      NoteRef(
        id: 'c1',
        path: 'people/carl.typ',
        title: 'Carl',
        outgoingLinks: const [],
      ),
    ];
    index = VaultIndex(
      notesByPath: {for (final note in notes) note.path: note},
      backlinksByTarget: const {},
    );
  });

  Future<void> writeFeedback(List<Map<String, Object?>> rows) async {
    await storage.writeText(
      '$enrichFeedbackDir/dev.jsonl',
      '${rows.map(jsonEncode).join('\n')}\n',
    );
  }

  Map<String, Object?> feedback(
    String surface,
    String entity,
    String decision,
    String at, {
    String? proposedBy,
  }) => {
    'note': 'daily/a.typ',
    'surface': surface,
    'entity': entity,
    'decision': decision,
    'at': at,
    'proposed_by': ?proposedBy,
  };

  test('links without ledger rows have source status', () async {
    expect(await loadLinkStatuses(storage, index, 'daily/a.typ'), {
      'Berta': LinkStatus.source,
      'Carl': LinkStatus.source,
    });
  });

  test('feedback distinguishes automatic and human accepts', () async {
    await writeFeedback([
      feedback(
        'Berta',
        'b1',
        'accept',
        '2026-01-01T10:00:00Z',
        proposedBy: 'auto',
      ),
      feedback('Carl', 'c1', 'accept', '2026-01-01T10:00:00Z'),
    ]);

    expect(await loadLinkStatuses(storage, index, 'daily/a.typ'), {
      'Berta': LinkStatus.machine,
      'Carl': LinkStatus.user,
    });
  });

  test('a later rejection makes the link outdated', () async {
    await writeFeedback([
      feedback(
        'Berta',
        'b1',
        'accept',
        '2026-01-01T10:00:00Z',
        proposedBy: 'auto',
      ),
      feedback('Berta', 'b1', 'reject', '2026-01-02T10:00:00Z'),
    ]);

    expect(
      (await loadLinkStatuses(storage, index, 'daily/a.typ'))['Berta'],
      LinkStatus.outdated,
    );
  });

  test(
    'links match ids and titles ignoring case, retaining link text',
    () async {
      final source = index.notesByPath['daily/a.typ']!;
      final idAndCaseVariant = source.copyWith(
        outgoingLinks: const ['b1', 'berta'],
      );
      final idIndex = VaultIndex(
        notesByPath: {...index.notesByPath, 'daily/a.typ': idAndCaseVariant},
        backlinksByTarget: const {},
      );

      expect(await loadLinkStatuses(storage, idIndex, 'daily/a.typ'), {
        'b1': LinkStatus.source,
        'berta': LinkStatus.source,
      });
    },
  );

  test('a note path absent from the index gives an empty map', () async {
    expect(
      await loadLinkStatuses(storage, index, 'daily/missing.typ'),
      isEmpty,
    );
  });

  test('an accepted decision ledger row marks its link as user', () async {
    await storage.writeText(
      '$decisionsDir/dev.jsonl',
      '${jsonEncode({'at': '2026-01-01T10:00:00Z', 'device': 'dev', 'source': 'incoming', 'action': 'accepted', 'item': 'daily/a.typ', 'target': 'c1'})}\n',
    );

    expect(
      (await loadLinkStatuses(storage, index, 'daily/a.typ'))['Carl'],
      LinkStatus.user,
    );
  });

  test('malformed feedback ledger lines are skipped', () async {
    await storage.writeText(
      '$enrichFeedbackDir/dev.jsonl',
      '${jsonEncode(feedback('Berta', 'b1', 'accept', '2026-01-01T10:00:00Z'))}\n{"note":"daily/a.typ","surface":"half line',
    );

    expect(
      (await loadLinkStatuses(storage, index, 'daily/a.typ'))['Berta'],
      LinkStatus.user,
    );
  });
}
