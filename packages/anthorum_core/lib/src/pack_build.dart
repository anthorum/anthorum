/// Builds `.anthorumpack` files; [ModulePack] reads them.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import 'ai_pack.dart';
import 'module_pack.dart' show ModulePack;

/// A `.anthorumpack` holding only [piece] as `settings/ai.json`; it needs the
/// AI helpers extension. [piece] is validated first.
Uint8List buildAiSettingsPack({
  required String id,
  required String name,
  required Map<String, Object?> piece,
  String version = '1.0.0',
  String? description,
  DateTime? builtAt,
}) {
  final bytes = Uint8List.fromList(
    utf8.encode(
      const JsonEncoder.withIndent(
        '  ',
      ).convert(validateAiSettingsPiece(piece)),
    ),
  );
  final manifest = {
    'schema': 1,
    'id': id,
    'name': name,
    'version': version,
    'unit': 'settings',
    'description': ?description,
    'requires': {
      'builtin': ['ai'],
    },
    'files': [
      {'path': aiSettingsPiecePath, 'sha256': sha256.convert(bytes).toString()},
    ],
  };
  final manifestBytes = utf8.encode(
    const JsonEncoder.withIndent('  ').convert(manifest),
  );
  final archive = Archive()
    ..addFile(ArchiveFile('manifest.json', manifestBytes.length, manifestBytes))
    ..addFile(ArchiveFile(aiSettingsPiecePath, bytes.length, bytes));
  return Uint8List.fromList(
    ZipEncoder().encodeBytes(
      archive,
      modified: (builtAt ?? DateTime.now()).toUtc(),
    ),
  );
}

/// A `kind: vault` `.anthorumpack` holding [files] (vault path -> bytes) as they
/// are. The same input gives the same bytes. Throws [FormatException] for
/// anything [ModulePack.parse] refuses.
Uint8List buildVaultPack({
  required String id,
  required String name,
  required String version,
  required Map<String, Uint8List> files,
  String? description,
  String? requiresApp,
}) {
  final entries = {
    for (final path in files.keys.toList()..sort()) 'vault/$path': files[path]!,
  };
  final manifest = {
    'schema': 1,
    'kind': 'vault',
    'id': id,
    'name': name,
    'version': version,
    'description': ?description,
    if (requiresApp != null) 'requires': {'app': requiresApp},
    'files': [
      for (final e in entries.entries)
        {'path': e.key, 'sha256': sha256.convert(e.value).toString()},
    ],
  };
  final all = {
    'manifest.json': Uint8List.fromList(
      utf8.encode(const JsonEncoder.withIndent('  ').convert(manifest)),
    ),
    ...entries,
  };
  ModulePack.parse(all);
  final archive = Archive();
  for (final e in all.entries) {
    archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
  }
  return Uint8List.fromList(
    ZipEncoder().encodeBytes(archive, modified: DateTime.utc(1980, 1, 1)),
  );
}
