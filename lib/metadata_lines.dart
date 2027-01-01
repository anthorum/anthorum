import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart';

/// Maps a part_of target (id, title, alias) to its note's id and title, or null.
({String id, String title})? Function(String) partOfResolver(
  Iterable<NoteRef> notes,
) {
  final all = notes.toList();
  final resolver = LinkResolver(all);
  final byPath = {for (final n in all) n.path: n};
  return (target) {
    final path = resolver.resolve(target).path;
    final n = path == null ? null : byPath[path];
    return n == null || n.id.isEmpty ? null : (id: n.id, title: n.title);
  };
}

/// A note's editable metadata as Logseq-style `key:: value` lines: aliases,
/// tags (without the derived kind tag), parents by title, then every text
/// property that one line can hold. One editing language for the header, the
/// Details card and lines typed at the top of a page.
String metadataLines(NoteRef note, Iterable<NoteRef> notes) {
  final resolve = partOfResolver(notes);
  final parentIds = partOfTargets(note.properties['part_of']);
  return [
    if (note.aliases.isNotEmpty) 'alias:: ${note.aliases.join(', ')}',
    if (note.tags.any((t) => t != note.kind))
      'tags:: ${note.tags.where((t) => t != note.kind).join(', ')}',
    if (parentIds.isNotEmpty)
      'part of:: ${parentIds.map((t) => resolve(t)?.title ?? t).join(', ')}',
    for (final key in _lineKeys(note).values)
      for (final value in _values(note.properties[key])) '$key:: $value',
  ].join('\n');
}

/// One text, or the texts of a detail with several values; else nothing.
List<String> _values(Object? value) => switch (value) {
  String() when value.isNotEmpty => [value],
  // A list of one stays hidden: its line would read back as a text.
  List() when value.length > 1 && value.every((item) => item is String) =>
    value.cast<String>(),
  _ => const [],
};

/// Lists the app itself keeps in a header: never edited as lines.
const _ownLists = {
  'adoptive_parents',
  'equipment',
  'keywords',
  'names',
  'parents',
  'partners',
  'peaks',
  picturesField,
  'stock',
};

/// The properties whose lines read back as the same values: the key a line
/// gives (`reading_status`) to the note's own (`Reading status`).
Map<String, String> _lineKeys(NoteRef note) {
  const fields = {'alias', 'aliases', 'tags', 'tag', 'part_of'};
  final keys = <String, String>{};
  final twice = <String>{};
  for (final MapEntry(:key, :value) in note.properties.entries) {
    final values = _values(value);
    if (key == 'part_of' || values.isEmpty) continue;
    if (value is List && _ownLists.contains(key)) continue;
    final name = key.toLowerCase().replaceAll(RegExp(r'[ -]+'), '_');
    bool readsBack(String value) {
      final line = '$key:: $value';
      final parsed = line.contains('\n') ? null : parsePropertyLine(line);
      return parsed != null && parsed.value == value && parsed.key == name;
    }

    if (fields.contains(name) || !values.every(readsBack)) continue;
    if (value is List && detailValue(name, values) is! List) continue;
    if (keys.containsKey(name)) twice.add(name);
    keys[name] = key;
  }
  return keys..removeWhere((key, _) => twice.contains(key));
}

/// The text properties that [metadataLines] leaves out because one line can't
/// hold them (`og:title`, a value of several lines). An edit keeps them.
List<String> metadataNotInLines(NoteRef note) {
  final shown = _lineKeys(note).values.toSet();
  return [
    for (final MapEntry(:key, :value) in note.properties.entries)
      if (key != 'part_of' &&
          value is String &&
          value.isNotEmpty &&
          !shown.contains(key))
        key,
  ];
}

/// The first of [lines] that is not a `name:: value` line, or null.
String? unreadableMetadataLine(String lines) => lines
    .split('\n')
    .map((line) => line.trim())
    .where((line) => line.isNotEmpty && parsePropertyLine(line) == null)
    .firstOrNull;

/// [source], the text of [note], after its [metadataLines] were edited to
/// [lines]: only what the person changed is written.
String editMetadataLines(
  String source,
  NoteRef note,
  String lines,
  Iterable<NoteRef> notes, {
  String? title,
  String? kind,
  Map<String, String> synonyms = const {},
}) {
  final after = applyMetadataLines(
    note,
    lines,
    notes,
    title: title,
    kind: kind,
  );
  final before = applyMetadataLines(note, metadataLines(note, notes), notes);
  final hasHeader = hasNoteHeader(source);
  // A detail typed in the text changes there: the header does not take it.
  for (final key in bodyDetailKeys(source, path: note.path)) {
    if (key == 'part_of') continue;
    if (jsonEncode(after.properties[key]) ==
        jsonEncode(before.properties[key])) {
      if (!hasHeader) after.properties.remove(key);
      continue;
    }
    // The header holds another value, the one that is shown: only that changes.
    if (hasHeader && _headerDiffers(source, note.path, key)) continue;
    final changed = replaceBodyDetail(
      source,
      key,
      after.properties[key],
      path: note.path,
    );
    if (changed == null) continue;
    source = changed;
    after.properties.remove(key);
  }
  final aliases = before.aliases.toSet().difference(after.aliases.toSet());
  if (aliases.isNotEmpty) {
    source = removeBodyAliases(source, aliases, path: note.path);
  }
  final tags = before.tags.toSet().difference(after.tags.toSet());
  if (tags.isNotEmpty) source = removeBodyTags(source, tags, synonyms);
  final resolve = partOfResolver(notes);
  final parents = partOfTargets(
    before.properties['part_of'],
  ).toSet().difference(partOfTargets(after.properties['part_of']).toSet());
  if (parents.isNotEmpty) {
    source = removeBodyPartOf(
      source,
      (name) => parents.contains(name) || parents.contains(resolve(name)?.id),
      path: note.path,
    );
  }
  if (!hasHeader) return replaceNoteHeader(source, after);
  return withHelperImport(changeNoteHeader(source, before, after));
}

/// Whether the header of [source] gives the detail [key] another value than the
/// lines of its text.
bool _headerDiffers(String source, String path, String key) {
  Object? read(String source) => scanNote(path, source).properties[key];
  return jsonEncode(read(source)) !=
      jsonEncode(read(removeNoteProperty(source, key)));
}

/// The header for [note] after editing its [lines]: aliases, tags and parents
/// are replaced by what the lines say; text properties taken out of the lines
/// are removed; what the lines never show (lists, maps, [metadataNotInLines])
/// is kept untouched. Parent titles that match a page are stored as its id.
NoteMetadataDraft applyMetadataLines(
  NoteRef note,
  String lines,
  Iterable<NoteRef> notes, {
  String? title,
  String? kind,
}) {
  // Titles are not unique (several pages may be called "IADE"): a parent the
  // note already has keeps its id; only new titles are looked up.
  final resolve = partOfResolver(notes);
  final ids = <String, String>{
    for (final target in partOfTargets(note.properties['part_of']))
      if (resolve(target) != null)
        resolve(target)!.title.toLowerCase(): resolve(target)!.id,
  };
  for (final n in notes) {
    ids.putIfAbsent(n.title.toLowerCase(), () => n.id);
  }
  List<String> csv(String value) => [
    for (final part in value.split(','))
      if (part.trim().isNotEmpty) part.trim(),
  ];
  final aliases = <String>[];
  final tags = <String>[];
  final parents = <String>[];
  final lineKeys = _lineKeys(note);
  final shown = lineKeys.values.toSet();
  final properties = <String, Object?>{
    for (final entry in note.properties.entries)
      if (entry.key != 'part_of' && !shown.contains(entry.key))
        entry.key: entry.value,
  };
  final typed = <String, List<String>>{};
  for (final line in lines.split('\n')) {
    final parsed = parsePropertyLine(line);
    if (parsed == null || parsed.value.isEmpty) continue;
    switch (parsed.key) {
      case 'alias' || 'aliases':
        aliases.addAll(csv(parsed.value));
      case 'tags' || 'tag':
        tags.addAll(csv(parsed.value));
      case 'part_of':
        parents.addAll(
          csv(parsed.value).map((name) => ids[name.toLowerCase()] ?? name),
        );
      default:
        (typed[parsed.key] ??= []).add(parsed.value);
    }
  }
  for (final MapEntry(:key, :value) in typed.entries) {
    properties[lineKeys[key] ?? key] = detailValue(key, value);
  }
  return NoteMetadataDraft(
    id: note.id,
    title: title ?? note.title,
    kind: kind ?? note.kind,
    project: note.project,
    date: note.date,
    tags: tags,
    aliases: aliases,
    properties: {
      ...properties,
      if (parents.isNotEmpty) 'part_of': partOfValue(parents, resolve),
    },
  );
}
