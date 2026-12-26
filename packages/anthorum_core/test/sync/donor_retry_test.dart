import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

class _Flaky extends LocalVaultStorage {
  _Flaky(super.root);
  var broken = false;

  @override
  Future<void> writeBytes(String path, List<int> bytes) => broken
      ? throw const FileSystemException('disk full')
      : super.writeBytes(path, bytes);
}

void main() {
  test('after a failed write the donor is written again (23.7)', () async {
    final root = await Directory.systemTemp.createTemp('donor_retry_');
    addTearDown(() => root.delete(recursive: true));
    final storage = _Flaky(root);
    await storage.createDirectory(AnthorumVaultPaths.indexDonors);
    VaultIndex index(String title) => VaultIndex(
      notesByPath: {
        'notes/a.typ': NoteRef(
          id: 'a',
          path: 'notes/a.typ',
          title: title,
          outgoingLinks: const [],
          contentHash: title,
          metadataSource: 'typst-query',
        ),
      },
      backlinksByTarget: const {},
      tasks: const [],
    );
    final donors = IndexDonorStore(storage);
    Future<String> donor() =>
        storage.readText('${AnthorumVaultPaths.indexDonors}/me.json');

    await donors.publish('me', index('Old'));
    storage.broken = true;
    await donors.publish('me', index('New'), previous: index('Old'));
    expect(donors.lastPublishError, isNotNull);

    // Nothing changed since, but the donor on disk is still the old one.
    storage.broken = false;
    await donors.publish('me', index('New'), previous: index('New'));
    expect(donors.lastPublishError, isNull);
    expect(await donor(), contains('New'));

    // A failure that left the right bytes on disk clears too.
    donors.lastPublishError = 'unreachable for a moment';
    await donors.publish('me', index('New'), previous: index('New'));
    expect(donors.lastPublishError, isNull);
  });
}
