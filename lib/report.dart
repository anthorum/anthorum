import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:anthorum_core/scanner.dart' show missingImagePlaceholders;
import 'package:typst_flutter/typst_flutter.dart';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/stay_awake.dart';

export 'package:anthorum_core/report.dart'
    show
        ReportFilter,
        generateReportSource,
        selectReportNotes,
        writeReportStorage;

class ReportPreparationException implements Exception {
  const ReportPreparationException(
    this.message, {
    this.attempts = 0,
    this.loadedPaths = const [],
  });

  final String message;
  final int attempts;
  final List<String> loadedPaths;

  @override
  String toString() => 'Report preparation failed: $message';
}

/// Plain-Typst notes never reach the theme, so the export paper is also set
/// ahead of the source; templated notes get the same page from the theme.
String withPaper(String source, String paper) =>
    '#set page(paper: "$paper", margin: 2cm)\n$source';

/// Whether two sets of files hold the same bytes under the same names.
bool sameFileBytes(Map<String, Uint8List> a, Map<String, Uint8List> b) =>
    a.length == b.length &&
    a.entries.every((file) => listEquals(file.value, b[file.key]));

/// A stand-in for each picture [source] shows that the vault holds neither from
/// its root nor beside the page at [path], so the page can still be shown. Each
/// is named without a leading slash, unlike a file that was read.
Future<Map<String, Uint8List>> missingPictureStandIns(
  VaultStorage storage,
  String source,
  String path,
) async {
  final folder = path.substring(0, path.lastIndexOf('/') + 1);
  final standIns = missingImagePlaceholders(
    source: source,
    notePath: '',
    available: const {},
  );
  final found = <String>{};
  for (final name in standIns.keys) {
    try {
      if (await storage.exists(name) || await storage.exists('$folder$name')) {
        found.add(name);
      }
    } catch (error, stack) {
      // Not known to be missing: the compiler says what is wrong.
      AppLog.instance?.record('look for a picture', error, stack);
      found.add(name);
    }
  }
  return {
    for (final entry in standIns.entries)
      if (!found.contains(entry.key)) entry.key: entry.value,
  };
}

/// Compiles Typst [source] straight to PDF bytes, without writing anything.
///
/// [files] is the same virtual filesystem the preview hands the compiler — the
/// helper, note assets, vendored packages and bibliography. Paper size applies
/// only to export. Kept separate from
/// [exportReportPdfStorage] because that one exists to persist a report *into*
/// the vault; this one exists so a note can leave the app (the share sheet), and
/// on a SAF vault there is no file path to hand anyone anyway.
Future<Uint8List> compileSourcePdf({
  required String source,
  required Map<String, Uint8List> files,
  String paper = 'a4',
}) => StayAwake.during('Exporting', () async {
  final compiler = await TypstCompiler.create();
  try {
    final document = await compiler.compile(
      source: withPaper(source, paper),
      files: files,
      inputs: {'tylog-paper': paper},
    );
    try {
      return await document.exportPdf();
    } finally {
      document.dispose();
    }
  } finally {
    compiler.dispose();
  }
});

/// Writes `<report>.pdf` next to the report source and also returns the bytes,
/// so a caller can hand them straight to the share sheet without re-reading
/// what it just wrote through SAF.
Future<
  ({
    String path,
    Uint8List bytes,
    List<String> loadedPaths,
    int loadedBytes,
    int attempts,
  })
>
exportReportPdfStorage(
  VaultStorage storage,
  String report, {
  String paper = 'a4',
}) async {
  final source = await storage.readText(report);
  final compiled = await compilePdfLoadingRequested(
    storage,
    withPaper(source, paper),
    inputs: {'tylog-paper': paper},
  );
  final output = '${report.substring(0, report.length - 4)}.pdf';
  await storage.writeBytes(output, compiled.bytes);
  return (
    path: output,
    bytes: compiled.bytes,
    loadedPaths: compiled.loadedPaths,
    loadedBytes: compiled.loadedBytes,
    attempts: compiled.attempts,
  );
}

/// Compiles [source] to PDF, loading only the files the compiler asks for:
/// each requested path goes through [resolve] to a vault path in [storage]
/// (default: the path itself, validated). [resolve] may throw to refuse one.
/// [prepare] may change a loaded `.typ` text before it is compiled.
Future<
  ({
    Uint8List bytes,
    int pages,
    List<String> loadedPaths,
    int loadedBytes,
    int attempts,
  })
>
compilePdfLoadingRequested(
  VaultStorage storage,
  String source, {
  Map<String, String>? inputs,
  String Function(String requested)? resolve,
  String Function(String text)? prepare,
}) => StayAwake.during(
  'Exporting',
  () => _compilePdf(
    storage,
    source,
    inputs: inputs,
    resolve: resolve,
    prepare: prepare,
  ),
);

Future<
  ({
    Uint8List bytes,
    int pages,
    List<String> loadedPaths,
    int loadedBytes,
    int attempts,
  })
>
_compilePdf(
  VaultStorage storage,
  String source, {
  Map<String, String>? inputs,
  String Function(String requested)? resolve,
  String Function(String text)? prepare,
}) async {
  final virtual = <String, Uint8List>{};
  final loadedPaths = <String>{};
  var loadedBytes = 0;
  var attempts = 0;
  final compiler = await TypstCompiler.create();
  try {
    while (true) {
      attempts++;
      try {
        final document = await compiler.compile(
          source: source,
          files: virtual,
          inputs: inputs,
        );
        await compiler.takeRequestedFiles();
        try {
          return (
            bytes: await document.exportPdf(),
            pages: document.pageCount,
            loadedPaths: loadedPaths.toList()..sort(),
            loadedBytes: loadedBytes,
            attempts: attempts,
          );
        } finally {
          document.dispose();
        }
      } on TypstCompileException catch (error) {
        final requested = (await compiler.takeRequestedFiles()).toSet();
        final missing =
            requested.where((path) => !virtual.containsKey(path)).toList()
              ..sort();
        if (missing.isEmpty) {
          throw ReportPreparationException(
            error.toString(),
            attempts: attempts,
            loadedPaths: loadedPaths.toList()..sort(),
          );
        }
        for (final path in missing) {
          try {
            final vaultPath = resolve == null ? path : resolve(path);
            validateVaultPath(vaultPath);
            if (!await storage.exists(vaultPath)) {
              throw StateError('file does not exist');
            }
            final bytes = await storage.readBytes(vaultPath);
            virtual[path] =
                prepare != null &&
                    vaultPath.endsWith('.typ') &&
                    !vaultPath.startsWith('_system/')
                ? utf8.encode(prepare(utf8.decode(bytes)))
                : bytes;
            loadedPaths.add(vaultPath);
            loadedBytes += bytes.length;
          } catch (cause) {
            throw ReportPreparationException(
              '$path: $cause',
              attempts: attempts,
              loadedPaths: loadedPaths.toList()..sort(),
            );
          }
        }
      }
    }
  } finally {
    compiler.dispose();
  }
}
