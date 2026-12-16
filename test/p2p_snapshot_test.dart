import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:crypto/crypto.dart';
import 'package:anthorum/widgets/settings/p2p_snapshot.dart';
import 'support/temp_dir.dart';

void main() {
  test('creates a synthetic folder for streaming', () async {
    final root = await Directory.systemTemp.createTemp('p2p-folder-');
    addTearDown(() => deleteTempDir(root));
    final folder = await createScratchFolder(root);
    expect(
      await File('${folder.path}/notes/note-0.typ').readAsString(),
      contains('Scratch note 0'),
    );
    expect(
      await File('${folder.path}/assets/payload.bin').length(),
      128 * 1024,
    );
  });

  test(
    'synthetic folder snapshot verifies and restores into a fresh folder',
    () async {
      final root = await Directory.systemTemp.createTemp('p2p-test-');
      addTearDown(() => deleteTempDir(root));
      final snapshot = createScratchSnapshot();
      final destination = await restoreScratchSnapshot(snapshot, root);
      expect(
        await File('${destination.path}/notes/welcome.typ').readAsString(),
        contains('scratch'),
      );
      expect(
        await File('${destination.path}/assets/sample.bin').readAsBytes(),
        [0, 1, 2, 255],
      );
      final again = await restoreScratchSnapshot(snapshot, root);
      expect(again.path, isNot(destination.path));
    },
  );

  test(
    'verifies restored files and detects corruption or missing files',
    () async {
      final root = await Directory.systemTemp.createTemp('p2p-verify-');
      addTearDown(() => deleteTempDir(root));
      final snapshot = createScratchSnapshot();
      final restored = await restoreScratchSnapshot(snapshot, root);
      expect(await verifyScratchSnapshot(snapshot, restored), 3);
      final asset = File('${restored.path}/assets/sample.bin');
      await asset.writeAsBytes([42]);
      expect(
        () => verifyScratchSnapshot(snapshot, restored),
        throwsFormatException,
      );
      await asset.delete();
      expect(
        () => verifyScratchSnapshot(snapshot, restored),
        throwsFormatException,
      );
    },
  );

  test('generated scratch folder contains 200 notes and assets', () async {
    final root = await Directory.systemTemp.createTemp('p2p-fixture-');
    addTearDown(() => deleteTempDir(root));
    final snapshot = await createRepresentativeScratchSnapshot(root);
    final restored = await restoreScratchSnapshot(snapshot, root);
    final notes = await Directory('${restored.path}/notes').list().toList();
    expect(notes.length, 200);
    expect(
      await File('${restored.path}/assets/payload.bin').length(),
      128 * 1024,
    );
  });

  test('changed scratch blobs restore a complete fresh snapshot', () async {
    final root = await Directory.systemTemp.createTemp('p2p-delta-');
    addTearDown(() => deleteTempDir(root));
    final baseline = await createRepresentativeScratchSnapshot(root);
    final changed = jsonDecode(baseline) as Map<String, dynamic>;
    final files = changed['files'] as List<dynamic>;
    final first = files.first as Map<String, dynamic>;
    final replacement = utf8.encode('Changed synthetic note');
    first['data'] = base64Encode(replacement);
    first['sha256'] = sha256.convert(replacement).toString();
    final delta = createScratchDelta(baseline, jsonEncode(changed));
    expect((jsonDecode(delta)['files'] as List).length, 1);
    expect(utf8.encode(delta).length, lessThan(utf8.encode(baseline).length));
    final restored = await restoreScratchDelta(delta, root);
    expect(
      await File('${restored.path}/${first['path']}').readAsBytes(),
      replacement,
    );
    expect(await Directory('${restored.path}/notes').list().length, 200);
    final bad = jsonDecode(delta) as Map<String, dynamic>;
    bad['baselineSha256'] = 'wrong';
    expect(
      () => restoreScratchDelta(jsonEncode(bad), root),
      throwsFormatException,
    );
  });

  test('rejects tampered or unsafe snapshots before creating files', () async {
    final root = await Directory.systemTemp.createTemp('p2p-test-');
    addTearDown(() => deleteTempDir(root));
    final snapshot =
        jsonDecode(createScratchSnapshot()) as Map<String, dynamic>;
    final files = snapshot['files'] as List<dynamic>;
    (files.first as Map<String, dynamic>)['path'] = '../escape';
    expect(
      () => restoreScratchSnapshot(jsonEncode(snapshot), root),
      throwsFormatException,
    );
    expect(await root.list().toList(), isEmpty);
    (files.first as Map<String, dynamic>)['path'] = 'safe.typ';
    (files.first as Map<String, dynamic>)['sha256'] = 'wrong';
    expect(
      () => restoreScratchSnapshot(jsonEncode(snapshot), root),
      throwsFormatException,
    );
    expect(await root.list().toList(), isEmpty);
  });
}
