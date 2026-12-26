import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:archive/archive.dart';
import 'package:anthorum/module_pack_io.dart';
import 'package:anthorum_core/anthorum_core.dart';
import '../support/temp_dir.dart';

// Set ANTHORUM_PORTUGUESE_PACK=/path/to/pt-pt-a2b1.anthorumpack to run.
void main() {
  test('a number for a name or a note that is not text is refused', () {
    Map<String, Uint8List> archive(
      Map<String, Object?> extra,
      List<int> note,
    ) => {
      'notes/a.typ': Uint8List.fromList(note),
      'manifest.json': Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'schema': 1,
            'id': 'demo',
            ...extra,
            'files': [
              {
                'path': 'notes/a.typ',
                'sha256': sha256.convert(note).toString(),
              },
            ],
          }),
        ),
      ),
    };
    for (final bad in [
      archive(const {'name': 5}, const [65]),
      archive(const {'version': 2}, const [65]),
      archive(const {}, const [0xff, 0xfe]),
    ]) {
      expect(() => ModulePack.parse(bad), throwsFormatException);
    }
  });

  final packPath = Platform.environment['ANTHORUM_PORTUGUESE_PACK'];
  test(
    'real course pack installs and scans back with scheduled tasks and audio',
    () async {
      final pack = await readModulePack(File(packPath!));
      final dir = await Directory.systemTemp.createTemp('pack_vault_');
      addTearDown(() => deleteTempDir(dir));
      final storage = LocalVaultStorage(dir);
      final r = await installModule(storage, pack, DateTime(2026, 11, 2));
      expect(r.skipped, isEmpty);

      final index = await scanVaultStorage(storage);
      final lessons = index.notes.where((n) => n.id.startsWith(pack.id));
      expect(lessons, hasLength(72));
      final due = index.tasks.map((t) => t.due).toSet();
      expect(index.tasks, hasLength(72));
      // Lesson 1 on the start date, lesson 7 skips the rest day (7th).
      expect(
        index.tasks.firstWhere((t) => t.id.endsWith('0001-task')).due,
        '2026-11-02',
      );
      expect(
        index.tasks.firstWhere((t) => t.id.endsWith('0007-task')).due,
        '2026-11-09',
      );
      expect(due.length, 72);
      final audio = lessons
          .expand((n) => n.attachments)
          .where((a) => a.kind == 'audio');
      expect(audio, isNotEmpty);
      for (final a in audio) {
        expect(await storage.exists(a.path), isTrue, reason: a.path);
      }
    },
    skip: packPath == null ? 'ANTHORUM_PORTUGUESE_PACK not set' : false,
    timeout: const Timeout(Duration(minutes: 10)),
  );

  test('a large pack is read off the UI isolate, a huge one refused', () async {
    final note = Uint8List.fromList(
      utf8.encode(
        [for (var i = 0; i < 60000; i++) '${i * 7919 % 99991}'].join(),
      ),
    );
    final zip = ZipEncoder().encodeBytes(
      Archive()
        ..add(ArchiveFile.bytes('notes/a.typ', note))
        ..add(
          ArchiveFile.string(
            'manifest.json',
            jsonEncode({
              'schema': 1,
              'id': 'demo',
              'files': [
                {
                  'path': 'notes/a.typ',
                  'sha256': sha256.convert(note).toString(),
                },
              ],
            }),
          ),
        ),
      level: 0,
    );
    expect(zip.length, greaterThan(256 * 1024));
    expect((await readModulePackBytes(zip)).files['notes/a.typ'], note);

    final dir = await Directory.systemTemp.createTemp('pack_big_');
    addTearDown(() => deleteTempDir(dir));
    final file = File('${dir.path}/big.anthorumpack');
    final out = await file.open(mode: FileMode.write);
    await out.truncate(maxPackBytes + 1);
    await out.close();
    await expectLater(
      readModulePack(file),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('200 MB'),
        ),
      ),
    );
  });
}
