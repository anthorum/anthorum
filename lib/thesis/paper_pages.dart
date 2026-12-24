import 'package:anthorum/bibliography.dart';
import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/scanner.dart'
    show NoteMetadataDraft, serializeNoteHeader;
import 'package:anthorum_core/values.dart' show typstString;

/// The unique PDF named `<surname>-<year>-…`; title words only break ties,
/// because real file names truncate and abbreviate titles. Null when none or
/// when the best candidates tie.
String? matchPdf(HayagrivaEntry entry, List<String> pdfNames) {
  final named = entry.file?.split('/').last;
  if (named != null && named.isNotEmpty) {
    return pdfNames.contains(named) ? named : null;
  }
  final surname = _asciiFold((entry.author ?? '').toLowerCase()).trim();
  final year = entry.year?.trim() ?? '';
  final words = RegExp(r'[a-z]{4,}')
      .allMatches(_asciiFold(entry.title.toLowerCase()))
      .map((match) => match.group(0)!)
      .toSet();
  final key = RegExp(r'^([a-z]+)(\d{4})').firstMatch(entry.key.toLowerCase());
  // `de-clercq-2024-…` or `eu-cap-2023-…` against the key `declercq2024…`.
  bool byKey(String folded) {
    final file = RegExp(r'^(.+?)-(\d{4})-').firstMatch(folded);
    if (key == null || file == null || file[2] != key[2]) return false;
    final stem = file[1]!.replaceAll('-', '');
    return stem == key[1] || stem.endsWith(key[1]!);
  }

  final candidates = [
    for (final name in pdfNames)
      if (_asciiFold(name.toLowerCase()) case final folded
          when folded.startsWith('$surname-$year') || byKey(folded))
        name,
  ];
  if (candidates.length <= 1) return candidates.singleOrNull;
  int shared(String name) {
    final folded = _asciiFold(name.toLowerCase());
    return words.where(folded.contains).length;
  }

  final best = candidates.map(shared).reduce((a, b) => a > b ? a : b);
  final top = candidates.where((name) => shared(name) == best).toList();
  return top.length == 1 ? top.single : null;
}

// Each string pairs a base letter with its accented form: "aá" maps a -> á.
const _bibAccents = {
  "'": 'aáeéiíoóuúyýcćnńsśzźAÁEÉIÍOÓUÚYÝCĆNŃSŚZŹ',
  '`': 'aàeèiìoòuùAÀEÈIÌOÒUÙ',
  '^': 'aâeêiîoôuûAÂEÊIÎOÔUÛ',
  '"': 'aäeëiïoöuüyÿAÄEËIÏOÖUÜ',
  '~': 'aãnñoõAÃNÑOÕ',
  'c': 'cçCÇ',
};

String cleanBibText(String raw) => raw
    .replaceAllMapped(
      RegExp(r"""\\(['`^"~]|c(?=[\s{cC]))\s*\{?\\?([A-Za-z])\}?"""),
      (match) {
        final pairs = _bibAccents[match[1]]!;
        for (var i = 0; i + 1 < pairs.length; i += 2) {
          if (pairs[i] == match[2]) return pairs[i + 1];
        }
        return match[2]!;
      },
    )
    .replaceAll(r'\&', '&')
    .replaceAll('{', '')
    .replaceAll('}', '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

String paperPageSource(
  HayagrivaEntry entry, {
  required String id,
  String? pdfVaultPath,
}) {
  final properties = <String, Object?>{
    'citekey': entry.key,
    if (entry.doi != null) 'doi': entry.doi,
    if (entry.year != null) 'year': entry.year,
    if (entry.authors != null) 'authors': cleanBibText(entry.authors!),
  };
  final header = serializeNoteHeader(
    NoteMetadataDraft(
      id: id,
      title: cleanBibText(entry.title),
      kind: 'paper',
      aliases: [entry.key],
      properties: properties,
    ),
  );
  return '#import "/_system/$helperName.typ" as $helperName\n\n'
      '$header\n\n'
      '${pdfVaultPath == null ? '' : '#$helperName.attachment(${typstString('/$pdfVaultPath')}, kind: "file")[PDF]\n\n'}'
      '= My thoughts\n\n= Marked passages\n';
}

String _asciiFold(String value) => value
    .replaceAll('á', 'a')
    .replaceAll('à', 'a')
    .replaceAll('â', 'a')
    .replaceAll('ä', 'a')
    .replaceAll('é', 'e')
    .replaceAll('è', 'e')
    .replaceAll('ê', 'e')
    .replaceAll('ë', 'e')
    .replaceAll('í', 'i')
    .replaceAll('ì', 'i')
    .replaceAll('î', 'i')
    .replaceAll('ï', 'i')
    .replaceAll('ó', 'o')
    .replaceAll('ò', 'o')
    .replaceAll('ô', 'o')
    .replaceAll('ö', 'o')
    .replaceAll('ú', 'u')
    .replaceAll('ù', 'u')
    .replaceAll('û', 'u')
    .replaceAll('ü', 'u')
    .replaceAll('ñ', 'n')
    .replaceAll('ç', 'c');
