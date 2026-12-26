import 'package:yaml/yaml.dart';

class HayagrivaEntry {
  const HayagrivaEntry({
    required this.key,
    required this.type,
    required this.title,
    this.author,
    this.year,
    this.doi,
    this.authors,
    this.file,
    this.source = 'yml',
  });

  final String key;
  final String type;
  final String title;

  /// First author's surname, when known (Zotero snapshot entries).
  final String? author;
  final String? year;
  final String? doi;
  final String? authors;

  /// The BibTeX `file` field (a path to the PDF), when present.
  final String? file;

  /// 'yml' for `_system/bibliography.yml`, 'zotero' for `_system/zotero.bib`.
  final String source;
}

List<HayagrivaEntry> parseHayagrivaBibliography(String source) {
  final document = loadYaml(source);
  if (document == null) return const [];
  if (document is! YamlMap) {
    throw const FormatException('Hayagriva bibliography must be a YAML map.');
  }
  final entries = <HayagrivaEntry>[];
  for (final item in document.entries) {
    final key = item.key.toString();
    final value = item.value;
    if (value is! YamlMap) {
      throw FormatException('Bibliography entry $key must be a YAML map.');
    }
    final type = value['type']?.toString().trim() ?? '';
    final title = value['title']?.toString().trim() ?? '';
    if (type.isEmpty || title.isEmpty) {
      throw FormatException('Bibliography entry $key requires type and title.');
    }
    entries.add(HayagrivaEntry(key: key, type: type, title: title));
  }
  entries.sort((a, b) => a.key.compareTo(b.key));
  return entries;
}

/// Parses a BibLaTeX/BibTeX file (the Better BibTeX auto-export snapshot at
/// `_system/zotero.bib`). Hand-rolled on purpose — only key, type, title,
/// first-author surname, and year are needed for the citation picker; Typst
/// itself compiles the file natively. Malformed entries are skipped rather
/// than thrown: a machine-generated snapshot must never brick the picker.
List<HayagrivaEntry> parseBibtexBibliography(
  String source, {
  String origin = 'zotero',
}) {
  final entries = <HayagrivaEntry>[];
  for (final (start: _, end: _, :type, :key, :fieldText) in _bibtexEntries(
    source,
  )) {
    final fields = _bibFields(fieldText);
    final title = _stripBraces(fields['title'] ?? '').trim();
    if (title.isEmpty) continue;
    final year =
        fields['year']?.trim() ??
        (fields['date'] != null && fields['date']!.trim().length >= 4
            ? fields['date']!.trim().substring(0, 4)
            : null);
    entries.add(
      HayagrivaEntry(
        key: key,
        type: type,
        title: title,
        author: _firstAuthorSurname(fields['author']),
        year: year == null || year.isEmpty ? null : year,
        doi: fields['doi'] == null ? null : _stripBraces(fields['doi']!).trim(),
        authors: fields['author'] == null
            ? null
            : _stripBraces(fields['author']!).trim(),
        file: fields['file'] == null
            ? null
            : _stripBraces(fields['file']!).trim(),
        source: origin,
      ),
    );
  }
  entries.sort((a, b) => a.key.compareTo(b.key));
  return entries;
}

/// Each BibTeX entry in [source]: from its `@` to after its close, with the
/// text after the key. Comments, preambles and strings are left out.
Iterable<({int start, int end, String type, String key, String fieldText})>
_bibtexEntries(String source) sync* {
  var i = 0;
  while (true) {
    final at = source.indexOf('@', i);
    if (at < 0) return;
    i = at + 1;
    final typeMatch = RegExp(r'[A-Za-z]+').matchAsPrefix(source, i);
    if (typeMatch == null) continue;
    final type = typeMatch.group(0)!.toLowerCase();
    final open = source.indexOf(RegExp(r'[{(]'), typeMatch.end);
    if (open < 0) return;
    // Only whitespace may sit between the entry type and its delimiter;
    // anything else (`@garbage` prose, emails) is not a BibTeX entry.
    if (source.substring(typeMatch.end, open).trim().isNotEmpty) continue;
    final close = _matchBrace(source, open);
    if (close < 0) return;
    i = close + 1;
    if (type == 'comment' || type == 'preamble' || type == 'string') continue;
    final body = source.substring(open + 1, close);
    final comma = body.indexOf(',');
    final key = comma < 0 ? '' : body.substring(0, comma).trim();
    if (key.isEmpty) continue;
    yield (
      start: at,
      end: close + 1,
      type: type,
      key: key,
      fieldText: body.substring(comma + 1),
    );
  }
}

/// The citation keys of the BibTeX entries in [source].
Set<String> bibtexKeys(String source) => {
  for (final entry in _bibtexEntries(source)) entry.key,
};

/// [source] without the BibTeX entries whose key is in [keys]. Typst refuses
/// a bibliography whose files share a key, so a preview drops the copies.
String withoutBibtexKeys(String source, Set<String> keys) {
  if (keys.isEmpty) return source;
  final out = StringBuffer();
  var last = 0;
  for (final entry in _bibtexEntries(source)) {
    if (!keys.contains(entry.key)) continue;
    out.write(source.substring(last, entry.start));
    last = entry.end;
  }
  return (out..write(source.substring(last))).toString();
}

/// Index of the delimiter closing the `{`/`(` at [open], honoring nested
/// `{…}` inside; -1 when unbalanced.
int _matchBrace(String source, int open) {
  final parenEntry = source[open] == '(';
  var braceDepth = 0;
  for (var i = open + 1; i < source.length; i++) {
    final c = source[i];
    if (c == '{') {
      braceDepth++;
    } else if (c == '}') {
      if (!parenEntry && braceDepth == 0) return i;
      braceDepth--;
    } else if (parenEntry && c == ')' && braceDepth == 0) {
      return i;
    }
  }
  return -1;
}

/// Splits `name = value, name = value, …` into a lowercase-keyed map. Values
/// may be `{…}` (nested braces ok), `"…"`, or a bare token; `#` concatenation
/// keeps only the first piece.
Map<String, String> _bibFields(String body) {
  final fields = <String, String>{};
  var i = 0;
  while (i < body.length) {
    final nameMatch = RegExp(
      r'\s*([A-Za-z][A-Za-z0-9_-]*)\s*=\s*',
    ).matchAsPrefix(body, i);
    if (nameMatch == null) {
      i++;
      continue;
    }
    final name = nameMatch.group(1)!.toLowerCase();
    i = nameMatch.end;
    if (i >= body.length) break;
    String value;
    final c = body[i];
    if (c == '{') {
      final close = _matchBrace(body, i);
      if (close < 0) break;
      value = body.substring(i + 1, close);
      i = close + 1;
    } else if (c == '"') {
      final close = body.indexOf('"', i + 1);
      if (close < 0) break;
      value = body.substring(i + 1, close);
      i = close + 1;
    } else {
      var end = i;
      while (end < body.length && body[end] != ',' && body[end] != '#') {
        end++;
      }
      value = body.substring(i, end).trim();
      i = end;
    }
    fields.putIfAbsent(name, () => value);
    final nextComma = body.indexOf(',', i);
    if (nextComma < 0) break;
    i = nextComma + 1;
  }
  return fields;
}

String _stripBraces(String value) => value
    .replaceAll('{', '')
    .replaceAll('}', '')
    .replaceAll(RegExp(r'\s+'), ' ');

String? _firstAuthorSurname(String? author) {
  if (author == null) return null;
  final first = _stripBraces(author).split(RegExp(r'\s+and\s+')).first.trim();
  if (first.isEmpty) return null;
  final comma = first.indexOf(',');
  if (comma >= 0) return first.substring(0, comma).trim();
  return first.split(' ').last;
}
