/// Repairs pages damaged by the 2026-11-13 bulk duplicate merge
/// (`tool/vault_dedupe.py`), and Logseq `key:: value` lines stranded below a
/// heading by an import.
///
/// The merge appended each duplicate as
/// `// merged from <path> id <id> tags … aliases … properties …`,
/// `== Merged from <title> (<date>)`, then the duplicate's whole body: its own
/// `= Title` heading and its Logseq property lines, printed as body text.
///
/// [repairMergeResidue] removes the comment line and the repeated title
/// heading, moves tags and titles into the page header, keeps dates as
/// date references, turns the remaining properties (url, source, …) into a
/// bullet list and drops import bookkeeping (status, processed, …). The
/// `== Merged from` heading stays: it tells the reader where the text came from.
library;

import 'heal_apply.dart';
import 'scanner.dart';
import 'values.dart';

/// `// merged from <path> id <id> tags …` as `tool/vault_dedupe.py` wrote it.
final _marker = RegExp(r'^// merged from (.+?) id (\S+) tags (.*)$');
final _mergedHeading = RegExp(
  r'^==[ \t]+Merged from (.+?)(?: \(\d{4}-\d{2}-\d{2}\))?[ \t]*$',
);
final _topHeading = RegExp(r'^=[ \t]+(.+?)[ \t]*$');
final _anyHeading = RegExp(r'^=+[ \t]+\S');
final _quoted = RegExp(r'"((?:\\.|[^"\\])*)"');
final _isoDate = RegExp(r'\d{4}-\d{2}-\d{2}');

/// A property line with a possibly markup-escaped key (`read\_status::`).
final _propertyLine = RegExp(
  r'^\s*(?:[-*]\s+)?((?:\\.|[^:\\\n])+?)\s*::(?:\s+(.*?))?\s*$',
);
final _secretKey = RegExp(
  r'pswrd|passw|passwd|secret|token|api[ _-]?key|backup[ _-]?code|2fa|login',
  caseSensitive: false,
);
final _markup = RegExp(r'#\w|\[\[|^\[.*\]$');
final _propertyKey = RegExp(r'^\p{L}[\p{L}\p{N} _-]{0,39}$', unicode: true);

/// Import bookkeeping with no meaning for the reader once merged.
const _dropKeys = {
  'type',
  'status',
  'read_status',
  'processed',
  'created',
  'updated',
  'id',
  'kind',
  'collapsed',
  'import_format',
  'import_source_name',
  'import_sha256',
  'llm_provider',
  'llm_model',
  'extraction',
};

class MergeRepair {
  const MergeRepair({
    required this.source,
    required this.markers,
    required this.headings,
    required this.propertyLines,
    required this.addedTags,
    required this.addedAliases,
  });

  /// The repaired page.
  final String source;

  /// `// merged from` lines removed.
  final int markers;

  /// Repeated `= Title` headings removed.
  final int headings;

  /// Stranded `key::` lines moved, converted or dropped.
  final int propertyLines;
  final List<String> addedTags, addedAliases;
}

/// True when [source] holds what [repairMergeResidue] repairs.
bool hasMergeResidue(String source) => repairMergeResidue(source) != null;

/// The repaired page, or null when there is nothing to repair (or the page
/// has no TyLog header, or [path] is protected).
MergeRepair? repairMergeResidue(String source, {String path = ''}) {
  if (isHealProtectedPath(path)) return null;
  final header = headerTagsAndAliases(source);
  if (header == null) return null;
  final title = _pageTitle(source);
  final names = {
    if (title != null) _fold(title),
    for (final alias in header.aliases) _fold(alias),
  };
  final tags = <String>[];
  final aliases = <String>[];
  final lines = source.split('\n');
  final out = <String>[];
  var markers = 0, headings = 0, properties = 0;
  // The page's own leading `key::` run is page metadata the scanner reads:
  // never touched. Everything after the first body text is stranded.
  var seenBody = false;
  var headerDone = false;
  // Inside a `== Merged from` section: the only place property runs and
  // repeated titles are residue. Elsewhere a `key::` run may be a template
  // (`tags:: тег1, тег2`) or per-block data (a movie log): left alone.
  String? mergedTitle;

  void addTag(String tag) {
    final value = tag.trim();
    if (value.isEmpty || header.tags.contains(value) || tags.contains(value)) {
      return;
    }
    tags.add(value);
  }

  void addAlias(String alias) {
    // Logseq brackets in a title (`Storyboarding]] in [[Blender`) are not
    // part of the name.
    final value = alias.replaceAll(RegExp(r'\[\[|\]\]'), '').trim();
    // A duplicate copy's file name, `Google Search (3)`, is noise once the
    // base name is known.
    final base = value.replaceFirst(RegExp(r'\s*\(\d{1,3}\)$'), '');
    if (value.isEmpty ||
        (base != value && names.contains(_fold(base))) ||
        !names.add(_fold(value))) {
      return;
    }
    aliases.add(value);
  }

  var i = 0;
  while (i < lines.length) {
    final line = lines[i];
    if (!headerDone) {
      out.add(line);
      if (line.trimRight() == ')') headerDone = true;
      i++;
      continue;
    }
    final marker = _marker.firstMatch(line.trimRight());
    if (marker != null) {
      markers++;
      final tagsPart = marker[3]!.split(' aliases ').first;
      for (final match in _quoted.allMatches(tagsPart)) {
        addTag(match[1]!.replaceAll(r'\"', '"'));
      }
      i++;
      // The `== Merged from X (date)` heading stays; a repeated `= X` and the
      // duplicate's property lines after it are the residue.
      var j = i;
      while (j < lines.length && lines[j].trim().isEmpty) {
        j++;
      }
      if (j < lines.length) {
        final heading = _mergedHeading.firstMatch(lines[j].trimRight());
        if (heading != null) {
          mergedTitle = unescapeMarkup(heading[1]!);
          out.add(lines[j]);
          i = j + 1;
          seenBody = true;
        }
      }
      if (mergedTitle != null) addAlias(mergedTitle);
      // Skip blanks, a repeated top-level title, blanks.
      var k = i;
      while (k < lines.length && lines[k].trim().isEmpty) {
        k++;
      }
      if (k < lines.length) {
        final top = _topHeading.firstMatch(lines[k].trimRight());
        if (top != null) {
          final text = _fold(unescapeMarkup(top[1]!));
          if ((mergedTitle != null && text == _fold(mergedTitle)) ||
              (title != null && text == _fold(title))) {
            headings++;
            out.add('');
            i = k + 1;
          }
        }
      }
      continue;
    }
    if (mergedTitle != null) {
      final top = _topHeading.firstMatch(line.trimRight());
      if (top != null) {
        final text = _fold(unescapeMarkup(top[1]!));
        if (text == _fold(mergedTitle) ||
            (title != null && text == _fold(title))) {
          headings++;
          i++;
          continue;
        }
      }
    }
    final property = _parse(line);
    if (property != null && seenBody && mergedTitle != null) {
      // A run of property lines below body text: stranded.
      final run = <({String key, String label, String value})>[];
      var j = i;
      while (j < lines.length) {
        final p = _parse(lines[j]);
        if (p == null) break;
        run.add(p);
        j++;
      }
      // One `Note:: x` line inside prose may be meant as text; a run of two
      // or more is Logseq metadata.
      // Never move or rewrite a line that may hold a secret.
      final secret = run.any(
        (p) => _secretKey.hasMatch(p.key) || _secretKey.hasMatch(p.value),
      );
      if (run.length >= 2 && !secret) {
        final terms = <String>[];
        for (final p in run) {
          properties++;
          final plain = unescapeMarkup(p.value).trim();
          switch (p.key) {
            // Markup in a value (`#tylog.ref-note(…)[movie]`) is not a name.
            case 'tags' || 'tag' when _markup.hasMatch(plain):
              terms.add('- ${p.label}: ${p.value.trim()}');
            case 'title' || 'alias' || 'aliases' when _markup.hasMatch(plain):
              terms.add('- ${p.label}: ${p.value.trim()}');
            case 'tags' || 'tag':
              legacyTagValues('tags:: $plain').forEach(addTag);
            case 'title' || 'alias' || 'aliases':
              for (final name in plain.split(p.key == 'title' ? '\n' : ',')) {
                addAlias(name.replaceAll(RegExp(r'^\[\[|\]\]$'), ''));
              }
            case 'journal_day' || 'date':
              final dates = _isoDate.allMatches(plain).map((m) => m[0]!);
              if (dates.isNotEmpty) {
                terms.add(
                  '- ${p.label}: ${dates.map((d) => '#tylog.date-ref("$d")[$d]').join(', ')}',
                );
              }
            case _ when _dropKeys.contains(p.key) || plain.isEmpty:
              break;
            default:
              terms.add('- ${p.label}: ${p.value.trim()}');
          }
        }
        out.addAll(terms);
        i = j;
        continue;
      }
    }
    if (line.trim().isNotEmpty &&
        !_anyHeading.hasMatch(line) &&
        property == null) {
      seenBody = true;
    }
    out.add(line);
    i++;
  }
  if (markers == 0 && headings == 0 && properties == 0) return null;
  var repaired = out.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n');
  if (tags.isNotEmpty || aliases.isNotEmpty) {
    repaired = replaceNoteFields(repaired, {
      if (tags.isNotEmpty) 'tags': _list([...header.tags, ...tags]),
      if (aliases.isNotEmpty) 'aliases': _list([...header.aliases, ...aliases]),
    });
  }
  if (repaired == source) return null;
  return MergeRepair(
    source: repaired,
    markers: markers,
    headings: headings,
    propertyLines: properties,
    addedTags: tags,
    addedAliases: aliases,
  );
}

String _list(List<String> values) {
  final seen = <String>{};
  final unique = [
    for (final v in values)
      if (seen.add(_fold(v))) v,
  ];
  return '(${unique.map(typstString).map((s) => '$s,').join(' ')})';
}

String _fold(String s) => foldPageName(s);

String? _pageTitle(String source) {
  final match = RegExp(
    r'^\s*title:\s*"((?:\\.|[^"\\])*)"',
    multiLine: true,
  ).firstMatch(source);
  return match?[1]!.replaceAll(r'\"', '"').replaceAll(r'\\', r'\');
}

({String key, String label, String value})? _parse(String line) {
  final match = _propertyLine.firstMatch(line);
  if (match == null) return null;
  final label = unescapeMarkup(match[1]!).trim();
  if (!_propertyKey.hasMatch(label)) return null;
  final key = label.toLowerCase().replaceAll(RegExp(r'[ -]+'), '_');
  return (
    key: key,
    label: label.replaceAll('_', ' ').replaceAll('-', ' '),
    value: match[2] ?? '',
  );
}
