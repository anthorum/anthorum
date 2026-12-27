import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/scanner.dart';
import 'package:anthorum_core/storage.dart';
import 'package:typst_flutter/typst_flutter.dart';

/// Whether Typst compiles [text] as the page at [path] of the vault in
/// [storage]. The compiler decides, not the note parser: that one reads a
/// header with a duplicate argument as if nothing was wrong.
///
/// A picture or included file the vault lacks does not make a page unreadable.
Future<bool> typstReadsPage(
  VaultStorage storage,
  String path,
  String text,
) async {
  final TypstCompiler compiler;
  try {
    compiler = await TypstCompiler.create();
  } catch (error) {
    // Native compilation is absent in the Flutter unit-test host.
    if (!'$error'.contains('Failed to load dynamic library')) rethrow;
    return _cliReadsPage(storage, path, text);
  }
  try {
    final files = <String, Uint8List>{};
    while (true) {
      try {
        final document = await compiler
            .compile(source: text, files: files)
            .timeout(const Duration(seconds: 30));
        document.dispose();
        return true;
      } on TypstCompileException {
        final missing = (await compiler.takeRequestedFiles())
            .where((file) => !files.containsKey(file))
            .toList();
        if (missing.isEmpty) return false;
        for (final file in missing) {
          files[file] = await _pageFile(storage, path, file);
        }
      }
    }
  } finally {
    compiler.dispose();
  }
}

/// The bytes of [file] for the page at [path]: a stand-in for a picture, and
/// nothing for a file the vault lacks.
Future<Uint8List> _pageFile(
  VaultStorage storage,
  String path,
  String file,
) async {
  final picture = imagePlaceholder(file);
  if (picture != null) return picture;
  final name = file.startsWith('/') ? file.substring(1) : file;
  final folder = path.substring(0, path.lastIndexOf('/') + 1);
  for (final candidate in {name, '$folder$name'}) {
    try {
      if (await storage.exists(candidate)) {
        return Uint8List.fromList(await storage.readBytes(candidate));
      }
    } catch (_) {
      // Not a path of this vault.
    }
  }
  return Uint8List(0);
}

Future<bool> _cliReadsPage(
  VaultStorage storage,
  String path,
  String text,
) async {
  final root = await Directory.systemTemp.createTemp('anthorum-page-check-');
  try {
    Future<void> write(String name, List<int> bytes) async {
      final file = File('${root.path}/$name');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes);
    }

    for (final name in helperNames) {
      final helper = helperPathFor(name);
      await write(helper, await _pageFile(storage, path, helper));
    }
    for (final picture in missingImagePlaceholders(
      source: text,
      notePath: path,
      available: const {},
    ).entries) {
      await write(picture.key, picture.value);
    }
    await write(path, utf8.encode(text));
    final typst = await Process.start('typst', [
      'compile',
      '--root',
      root.path,
      '${root.path}/$path',
      '${root.path}/page-check.pdf',
    ]);
    unawaited(typst.stdout.drain<void>());
    unawaited(typst.stderr.drain<void>());
    return await typst.exitCode.timeout(
          const Duration(seconds: 30),
          onTimeout: () {
            typst.kill(ProcessSignal.sigkill);
            throw TimeoutException('typst');
          },
        ) ==
        0;
  } finally {
    await root.delete(recursive: true);
  }
}
