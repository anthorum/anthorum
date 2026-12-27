import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/partial_files.dart';
import '../support/temp_dir.dart';

void main() {
  test(
    'archive read releases cached content and keeps the next entry readable',
    () async {
      final root = await Directory('.dart_tool').createTemp('archive-release-');
      addTearDown(() => deleteTempDir(root));
      final bytes = List<int>.filled(4096, 65);
      final zip = File('${root.path}/fixture.zip');
      await zip.writeAsBytes(
        ZipEncoder().encode(
          Archive()
            ..addFile(ArchiveFile('a.txt', bytes.length, bytes))
            ..addFile(ArchiveFile('b.txt', bytes.length, bytes)),
        ),
      );
      final input = InputFileStream(zip.path);
      final entries = ZipDecoder().decodeStream(input);
      final snapshot = RemoteArchiveSnapshot(
        source: zip,
        input: input,
        files: {for (final file in entries) file.name: file},
      );
      addTearDown(snapshot.close);
      final first = entries.first;
      expect(first.content, bytes);
      // A mark in the cached copy shows whether it is still the one in use.
      first.content[0] = 66;
      expect(first.content[0], 66, reason: 'content is cached');
      snapshot.read('a.txt');
      expect(first.content, bytes, reason: 'the cached copy was let go');
      expect(snapshot.read('a.txt'), bytes);
      expect(snapshot.read('b.txt'), bytes);
    },
  );

  test('a big file of the archive is unpacked and hashed apart', () async {
    final root = await Directory.systemTemp.createTemp('archive-big-');
    addTearDown(() => deleteTempDir(root));
    final big = Uint8List(PartialFiles.minBytes + 5)..fillRange(0, 5, 7);
    final small = Uint8List.fromList([1, 2, 3]);
    final zip = File('${root.path}/fixture.zip');
    await zip.writeAsBytes(
      ZipEncoder().encode(
        Archive()
          ..addFile(ArchiveFile('big.bin', big.length, big))
          ..addFile(ArchiveFile('small.bin', small.length, small)),
      ),
    );
    final input = InputFileStream(zip.path);
    final snapshot = RemoteArchiveSnapshot(
      source: zip,
      input: input,
      files: {
        for (final file in ZipDecoder().decodeStream(input)) file.name: file,
      },
    );
    addTearDown(snapshot.close);
    for (final (name, bytes) in [('big.bin', big), ('small.bin', small)]) {
      final (read, hash) = await snapshot.readHashed(name);
      expect(read, orderedEquals(bytes));
      expect(hash, '${sha256.convert(bytes)}');
      expect(await sha256Of(bytes), hash);
    }
  });
}
