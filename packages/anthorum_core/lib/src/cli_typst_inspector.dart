import 'dart:convert';
import 'dart:io';

import 'scanner.dart';

class CliTypstInspector implements TypstInspector {
  const CliTypstInspector(this.root, {this.executable = 'typst'});

  final Directory root;
  final String executable;

  /// The page as the query reads it. The sources of a citation are not in the
  /// page, and one `@key` it can't resolve would fail the whole query, so
  /// references are left out, as in the app. Included and not copied: paths
  /// relative to the page keep working and errors name its own lines.
  static String _query(String path) {
    final absolute = '/${path.replaceAll(r'\', '/')}'.replaceFirst('//', '/');
    final quoted = absolute.replaceAll('"', r'\"');
    return '#show ref: none\n#show cite: none\n#include "$quoted"\n';
  }

  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async {
    final int exitCode;
    final String output, errors;
    try {
      final process = await Process.start(executable, [
        'eval',
        'query(metadata)',
        '--root',
        root.absolute.path,
        '--in',
        '-',
      ], workingDirectory: root.absolute.path);
      final out = process.stdout.transform(utf8.decoder).join();
      final err = process.stderr.transform(utf8.decoder).join();
      try {
        process.stdin.write(_query(input.path));
        await process.stdin.close();
      } on IOException {
        // Typst stopped before it read its input; its error says why.
      }
      exitCode = await process.exitCode;
      output = await out;
      errors = await err;
    } on ProcessException catch (error) {
      throw StateError(
        'Typst executable not found; install Typst 0.15.0 or newer (${error.message})',
      );
    }
    if (exitCode != 0) {
      final message = errors.trim();
      throw StateError(
        message.isEmpty ? 'Typst metadata query failed' : message,
      );
    }
    return decodeTypstMetadataRecords(output);
  }
}
