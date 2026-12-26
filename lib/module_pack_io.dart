import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:anthorum_core/anthorum_core.dart';

export 'package:anthorum_core/anthorum_core.dart'
    show ModulePack, installModule, moduleRecordPath, uninstallModule;

/// Reads and verifies a `.anthorumpack` zip. Throws [FormatException].
Future<ModulePack> readModulePack(File file) async {
  if (await file.length() > maxPackBytes) throw _tooLarge;
  return readModulePackBytes(await file.readAsBytes());
}

/// No pack comes near this; a larger file would only fill the memory.
const maxPackBytes = 200 * 1024 * 1024;
const _tooLarge = FormatException('A pack can be 200 MB at most');

/// Unpacks [bytes], off the UI isolate when that takes a while.
Future<ModulePack> readModulePackBytes(List<int> bytes) async {
  if (bytes.length > maxPackBytes) throw _tooLarge;
  return bytes.length < 256 * 1024
      ? _unpack(bytes)
      : Isolate.run(() => _unpack(bytes));
}

ModulePack _unpack(List<int> bytes) {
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
