import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/maintenance.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/vault.dart';

VaultIndex _index(int count) => VaultIndex(
  notesByPath: {
    for (var i = 0; i < count; i++)
      'notes/n$i.typ': NoteRef(
        id: 'n$i',
        path: 'notes/n$i.typ',
        title: '',
        outgoingLinks: const [],
      ),
  },
  backlinksByTarget: const {},
);

Future<Map<String, List<int>>> _donorBytes(VaultStorage storage) async {
  final files = await storage.list(path: AnthorumVaultPaths.indexDonors);
  return {
    for (final file in files.where((entry) => !entry.isDirectory))
      file.path: await storage.readBytes(file.path),
  };
}

String _note(int i) =>
    '#show: tylog.note.with(id: "n$i", title: "N$i")\n\nBody $i.\n';

void main() {
  group('holdIndexPublish', () {
    test(
      'holds only a large enough index that shrank by more than one fifth',
      () {
        expect(holdIndexPublish(null, _index(0)), isFalse);
        expect(holdIndexPublish(_index(10), _index(10)), isFalse);
        expect(holdIndexPublish(_index(10), _index(8)), isFalse);
        expect(holdIndexPublish(_index(10), _index(7)), isTrue);
        expect(holdIndexPublish(_index(100), _index(80)), isFalse);
        expect(holdIndexPublish(_index(100), _index(79)), isTrue);
        expect(holdIndexPublish(_index(9), _index(0)), isFalse);
        expect(holdIndexPublish(_index(10), _index(11)), isFalse);
      },
    );
  });

  test(
    'a degraded build keeps the old index and donor until forced or restored',
    () async {
      final root = await Directory.systemTemp.createTemp('index-publish-hold-');
      addTearDown(() => root.delete(recursive: true));
      final storage = LocalVaultStorage(root);
      for (var i = 0; i < 10; i++) {
        await storage.writeText('notes/n$i.typ', _note(i));
      }
      final maintenance = VaultMaintenance(storage, publishDonor: true);

      final first = await maintenance.buildIndex(deviceId: 'dev');
      expect(first.notes, hasLength(10));
      expect(maintenance.indexPublishHeld, isFalse);
      final originalIndex = await storage.readBytes(AnthorumVaultPaths.index);
      final originalDonors = await _donorBytes(storage);

      Future<void> deleteThree() async {
        for (var i = 0; i < 3; i++) {
          await storage.delete('notes/n$i.typ');
        }
      }

      Future<void> restoreThree() async {
        for (var i = 0; i < 3; i++) {
          await storage.writeText('notes/n$i.typ', _note(i));
        }
      }

      await deleteThree();
      final held = await maintenance.buildIndex(deviceId: 'dev');
      expect(held.notes, hasLength(10));
      expect(maintenance.indexPublishHeld, isTrue);
      expect(
        await storage.readBytes(AnthorumVaultPaths.index),
        equals(originalIndex),
      );
      expect(await _donorBytes(storage), equals(originalDonors));
      expect(
        maintenance.donorProblems(held),
        contains(
          isA<PkmsProblem>()
              .having((problem) => problem.code, 'code', 'index-publish-held')
              .having(
                (problem) => problem.severity,
                'severity',
                PkmsSeverity.warning,
              ),
        ),
      );

      await restoreThree();
      final restored = await maintenance.buildIndex(deviceId: 'dev');
      expect(restored.notes, hasLength(10));
      expect(maintenance.indexPublishHeld, isFalse);

      await deleteThree();
      final heldAgain = await maintenance.buildIndex(deviceId: 'dev');
      expect(heldAgain.notes, hasLength(10));
      expect(maintenance.indexPublishHeld, isTrue);

      final forced = await maintenance.buildIndex(force: true, deviceId: 'dev');
      expect(forced.notes, hasLength(7));
      expect(maintenance.indexPublishHeld, isFalse);
      expect(
        await storage.readBytes(AnthorumVaultPaths.index),
        isNot(equals(originalIndex)),
      );
      expect(
        maintenance
            .donorProblems(forced)
            .where((problem) => problem.code == 'index-publish-held'),
        isEmpty,
      );
    },
  );
}
