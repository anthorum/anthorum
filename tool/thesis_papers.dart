import 'dart:io';

import 'package:anthorum/bibliography.dart';
import 'package:anthorum/thesis/paper_pages.dart';

Future<void> main(List<String> args) async {
  final options = _arguments(args);
  final bibPath = options['--bib'];
  final articlesPath = options['--articles'];
  final outPath = options['--out'];
  final vaultArticles = options['--vault-articles'];
  if ([bibPath, articlesPath, outPath, vaultArticles].any((v) => v == null)) {
    stderr.writeln(
      'Usage: dart run tool/thesis_papers.dart --bib <file> --articles <dir> '
      '--out <dir> --vault-articles <vault-relative-dir>',
    );
    exitCode = 2;
    return;
  }

  final bibFile = File(bibPath!);
  final articlesDir = Directory(articlesPath!);
  if (!await bibFile.exists() || !await articlesDir.exists()) {
    stderr.writeln('BibTeX file or articles directory does not exist.');
    exitCode = 2;
    return;
  }
  final entries = parseBibtexBibliography(await bibFile.readAsString());
  final pdfNames = await articlesDir
      .list()
      .where((entity) => entity is File)
      .map((entity) => entity.path.split(Platform.pathSeparator).last)
      .where((name) => name.toLowerCase().endsWith('.pdf'))
      .toList();
  final matched = <String, String>{};
  for (final entry in entries) {
    final pdf = matchPdf(entry, pdfNames);
    if (pdf != null) matched[entry.key] = pdf;
  }

  final outDir = Directory(outPath!);
  final targets = [
    ...entries.map((entry) => File('${outDir.path}/${entry.key}.typ')),
    File('${outDir.path}/_review.txt'),
  ];
  final existing = <String>[];
  for (final target in targets) {
    if (await FileSystemEntity.type(target.path) !=
        FileSystemEntityType.notFound) {
      existing.add(target.path);
    }
  }
  if (existing.isNotEmpty) {
    stderr.writeln(
      'Refusing to overwrite existing targets: ${existing.join(', ')}',
    );
    exitCode = 1;
    return;
  }
  if (entries.any(
    (entry) => entry.key.contains('/') || entry.key.contains('\\'),
  )) {
    stderr.writeln('BibTeX citekeys must not contain path separators.');
    exitCode = 2;
    return;
  }

  await outDir.create(recursive: true);
  final now = DateTime.now();
  final stamp =
      '${now.year.toString().padLeft(4, '0')}'
      '${now.month.toString().padLeft(2, '0')}'
      '${now.day.toString().padLeft(2, '0')}-'
      '${now.hour.toString().padLeft(2, '0')}'
      '${now.minute.toString().padLeft(2, '0')}'
      '${now.second.toString().padLeft(2, '0')}';
  for (final entry in entries) {
    final pdf = matched[entry.key];
    final pdfPath = pdf == null ? null : '$vaultArticles/$pdf';
    final id = '$stamp-${_slug(entry.key)}';
    await File('${outDir.path}/${entry.key}.typ').writeAsString(
      paperPageSource(entry, id: id, pdfVaultPath: pdfPath),
      flush: true,
    );
  }
  final unmatchedPdfs = pdfNames.where((pdf) => !matched.values.contains(pdf));
  final review = StringBuffer()
    ..writeln('Entries without a PDF:')
    ..writeAll(
      entries
          .where((entry) => !matched.containsKey(entry.key))
          .map((entry) => '- ${entry.key}: ${entry.title}\n'),
    )
    ..writeln()
    ..writeln('PDFs without an entry:')
    ..writeAll(unmatchedPdfs.map((pdf) => '- $pdf\n'));
  await File(
    '${outDir.path}/_review.txt',
  ).writeAsString(review.toString(), flush: true);
}

Map<String, String> _arguments(List<String> args) {
  const allowed = {'--bib', '--articles', '--out', '--vault-articles'};
  final result = <String, String>{};
  for (var i = 0; i < args.length; i += 2) {
    if (!allowed.contains(args[i]) ||
        i + 1 >= args.length ||
        args[i + 1].startsWith('--')) {
      return const {};
    }
    result[args[i]] = args[i + 1];
  }
  return result;
}

String _slug(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
    .replaceAll(RegExp(r'^-+|-+$'), '');
