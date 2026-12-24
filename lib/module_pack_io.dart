import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:anthorum_core/anthorum_core.dart';

export 'package:anthorum_core/anthorum_core.dart'
    show ModulePack, installModule, moduleRecordPath, uninstallModule;

/// Reads and verifies a `.anthorumpack` zip. Throws [FormatException].
Future<ModulePack> readModulePack(File file) async {
  return readModulePackBytes(await file.readAsBytes());
}

ModulePack readModulePackBytes(List<int> bytes) {
  final Archive zip;
  try {
    zip = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const FormatException('Not a valid .anthorumpack archive');
  }
  return ModulePack.parse({
    for (final entry in zip.files)
      if (entry.isFile) entry.name: Uint8List.fromList(entry.content),
  });
}
