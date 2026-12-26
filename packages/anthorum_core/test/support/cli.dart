import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// The command line, compiled: `Process.run(Platform.resolvedExecutable, [cliFile, 'init', ...])`.
///
/// `dart run bin/anthorum.dart` compiles all of it again for each call, about
/// 7 seconds; this file starts in 0.2. It is kept in `.dart_tool` and made
/// again when the code or a library version changed.
final String cliFile = _compiled();

String _compiled() {
  final folder = Directory('${Directory.current.path}/.dart_tool/test_cli')
    ..createSync(recursive: true);
  final file = File('${folder.path}/anthorum-${_fingerprint()}.dill');
  if (file.existsSync()) return file.path;
  // Test files run side by side: each makes its own, the rename is one step.
  final own = folder.createTempSync('build-');
  try {
    final made = File('${own.path}/anthorum.dill');
    final run = Process.runSync(Platform.resolvedExecutable, [
      'compile',
      'kernel',
      'bin/anthorum.dart',
      '-o',
      made.path,
    ]);
    if (run.exitCode != 0) throw StateError('${run.stdout}\n${run.stderr}');
    made.renameSync(file.path);
  } finally {
    own.deleteSync(recursive: true);
  }
  _dropOld(folder, keep: file.path);
  return file.path;
}

/// Everything the compiled file is made from, by content.
String _fingerprint() {
  final files = [
    for (final part in ['bin', 'lib'])
      ...Directory(part).listSync(recursive: true).whereType<File>(),
    File('../../pubspec.lock'),
  ]..sort((a, b) => a.path.compareTo(b.path));
  return sha256
      .convert([
        ...utf8.encode(Platform.version),
        for (final file in files) ...[
          ...utf8.encode('\n${file.path}\n'),
          ...sha256.convert(file.readAsBytesSync()).bytes,
        ],
      ])
      .toString()
      .substring(0, 16);
}

/// Files of older code; one of the last hour may be in use by another run.
void _dropOld(Directory folder, {required String keep}) {
  final limit = DateTime.now().subtract(const Duration(hours: 1));
  for (final file in folder.listSync().whereType<File>()) {
    if (file.path == keep) continue;
    try {
      if (file.lastModifiedSync().isBefore(limit)) file.deleteSync();
    } on FileSystemException {
      // Another test file removed it first.
    }
  }
}
