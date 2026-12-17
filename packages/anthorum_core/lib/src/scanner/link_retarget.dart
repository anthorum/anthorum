part of '../scanner.dart';

/// [source] with links pointed at new targets.
///
/// [links] maps an old wiki-link target to its new target: `[[old]]` and
/// `[[old|label]]` anywhere in the header or the text (never inside code,
/// raw text or comments) get the new target and keep their label. With
/// [keepWords], a link that had no label keeps the old target as its label.
/// [plain] maps a plain header value to its new value for the header keys in
/// [plainKeys] (a string value, or the items of a list), compared ignoring case.
/// Nothing else in [source] changes.
String retargetLinks(
  String source, {
  Map<String, String> links = const {},
  bool keepWords = false,
  Map<String, String> plain = const {},
  Set<String> plainKeys = const {},
}) {
  var result = source;
  final matches = _wikiLink.allMatches(_markupText(source)).toList();
  for (final match in matches.reversed) {
    final content = match.group(1)!;
    final separator = content.indexOf('|');
    final rawTarget = separator < 0 ? content : content.substring(0, separator);
    final target = rawTarget.trim();
    final replacement = links[target];
    if (replacement == null) continue;
    final start =
        match.start + 2 + rawTarget.length - rawTarget.trimLeft().length;
    final end = match.start + 2 + rawTarget.trimRight().length;
    if (start > end) continue;
    final label = keepWords && separator < 0 ? '|$target' : '';
    if (replacement == target && label.isEmpty) continue;
    result = result.replaceRange(
      start,
      match.start + 2 + rawTarget.length,
      '$replacement${source.substring(end, match.start + 2 + rawTarget.length)}$label',
    );
  }

  if (plain.isNotEmpty && plainKeys.isNotEmpty) {
    final properties = scanNote('x.typ', result).properties;
    final replacements = {
      for (final entry in plain.entries) entry.key.toLowerCase(): entry.value,
    };
    for (final key in plainKeys) {
      final value = properties[key];
      var changed = false;
      Object? replace(Object? item) {
        if (item is! String) return item;
        final replacement = replacements[item.toLowerCase()];
        if (replacement == null || replacement == item) return item;
        changed = true;
        return replacement;
      }

      final newValue = value is List
          ? value.map(replace).toList()
          : replace(value);
      if (changed) result = replaceNoteProperty(result, key, newValue);
    }
  }
  return result;
}
