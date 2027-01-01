part of '../scanner.dart';

/// Updates literal header tags while leaving computed values untouched.
String updateNoteTags(
  String source, {
  List<String> add = const [],
  String? remove,
}) {
  final call = _noteHeader(source);
  if (call == null) return source;
  final field = _locateTopLevelField(call.source, 'tags');
  if (field != null) {
    final value = call.source
        .substring(field.valueStart, field.valueEnd)
        .trim();
    if (!RegExp(
      r'^\(\s*(?:"(?:\\.|[^"\\])*"\s*(?:,\s*"(?:\\.|[^"\\])*"\s*)*,?\s*)?\)$',
    ).hasMatch(value)) {
      return source;
    }
  }
  final tags = _parseList(
    call.source,
    'tags',
  ).where((tag) => tag != remove).toList();
  for (final tag in add) {
    if (!tags.contains(tag)) tags.add(tag);
  }
  return replaceNoteFields(source, {
    'tags': '(${tags.map(typstString).join(', ')}${tags.isEmpty ? '' : ','})',
  });
}

/// Replaces selected note fields using the balanced Typst argument parser.
String replaceNoteFields(String source, Map<String, String> values) {
  final call = _noteHeader(source);
  if (call == null) throw StateError('No tylog.note header found');
  var header = call.source;
  for (final entry in values.entries) {
    if (!writableNoteFields.contains(entry.key)) {
      throw ArgumentError('Unsupported note field: ${entry.key}');
    }
    final field = _locateTopLevelField(header, entry.key);
    header = field == null
        ? _appendCallField(
            header,
            entry.key,
            entry.value,
            allowed: writableNoteFields,
          )
        : header.replaceRange(field.valueStart, field.valueEnd, entry.value);
  }
  return source.replaceRange(call.start, call.end, header);
}

/// Changes explicit parents while preserving the current metadata and body.
String replaceNotePartOf(
  String source,
  NoteMetadataDraft current,
  List<String> parents,
) => replaceNoteHeader(
  source,
  NoteMetadataDraft(
    id: current.id,
    title: current.title,
    kind: current.kind,
    project: current.project,
    date: current.date,
    tags: current.tags,
    aliases: current.aliases,
    properties: {...current.properties, 'part_of': parents.toSet().toList()},
  ),
  propertyKeys: const {'part_of'},
);

/// Gives [source] the metadata of [draft]. A page that has a header keeps it:
/// only the fields and properties that differ from what the page says now are
/// written, so a computed value (`datetime(…)`), an unknown field and a comment
/// stay as they are. [propertyKeys] limits the change to these properties.
String replaceNoteHeader(
  String source,
  NoteMetadataDraft draft, {
  Set<String>? propertyKeys,
}) {
  if (_noteHeader(source) == null) return rewriteNoteHeader(source, draft);
  if (propertyKeys != null) {
    for (final key in propertyKeys) {
      source = replaceNoteProperty(source, key, draft.properties[key]);
    }
    return source;
  }
  return withHelperImport(
    changeNoteHeader(
      source,
      NoteMetadataDraft.fromNote(scanNote('', source)),
      draft,
    ),
  );
}

/// [source] with only what differs between [before] and [after] changed in its
/// header.
String changeNoteHeader(
  String source,
  NoteMetadataDraft before,
  NoteMetadataDraft after,
) {
  List<String> ownTags(NoteMetadataDraft draft) {
    final derived = _kindTag(draft.kind).map(normalizeTag).toSet();
    return [
      for (final tag in draft.tags)
        if (!derived.contains(normalizeTag(tag))) tag,
    ];
  }

  String text(String? value) =>
      value == null || value.isEmpty ? 'none' : typstString(value);
  final fields = <String, String>{
    if (after.id != before.id) 'id': typstString(after.id),
    if (after.title != before.title) 'title': typstString(after.title),
    if (after.kind != before.kind) 'kind': typstString(after.kind),
    if (text(after.date) != text(before.date)) 'date': text(after.date),
    if (!_sameValue(ownTags(after), ownTags(before)))
      'tags': _typstList(ownTags(after)),
    if (!_sameValue(after.aliases, before.aliases))
      'aliases': _typstList(after.aliases),
    if (text(after.project) != text(before.project))
      'project': text(after.project),
  };
  if (fields.isNotEmpty) source = replaceNoteFields(source, fields);
  for (final key in before.properties.keys) {
    if (!after.properties.containsKey(key)) {
      source = removeNoteProperty(source, key);
    }
  }
  for (final MapEntry(:key, :value) in after.properties.entries) {
    if (!before.properties.containsKey(key) ||
        !_sameValue(value, before.properties[key])) {
      source = replaceNoteProperty(source, key, value);
    }
  }
  return source;
}

/// [source] with everything after its header replaced by [body].
String replaceNoteBody(String source, String body) {
  final call = _noteHeader(source);
  if (call == null) throw StateError('No tylog.note header found');
  return '${source.substring(0, call.end)}\n\n$body';
}

bool _sameValue(Object? a, Object? b) => _typstValue(a) == _typstValue(b);

/// Writes the whole header again from [draft], in the app's own form. What the
/// draft does not hold is gone: for a page without a header, and to compare a
/// page with what the app would write.
String rewriteNoteHeader(String source, NoteMetadataDraft draft) {
  final header = serializeNoteHeader(draft);
  final call = _noteHeader(source);
  final String withHeader;
  if (call != null) {
    withHeader = source.replaceRange(call.start, call.end, header);
  } else {
    final importEnd = source.startsWith('#import ')
        ? source.indexOf('\n') + 1
        : 0;
    withHeader = source.replaceRange(importEnd, importEnd, '$header\n\n');
  }
  // `tylog.note.with(...)` is meaningless without the helper import — a legacy
  // note that never had it (e.g. a hand-authored `.typ`) would fail to compile
  // once we add the managed header. Guarantee the import is present.
  return withHelperImport(withHeader);
}

/// Prepends the helper import when [text] calls into `tylog.` without it.
///
/// A `#tylog.ref-note(...)` in a file with no `#import "/_system/tylog.typ"` is
/// `unknown variable: tylog` — the note does not compile, its metadata query
/// fails, and every reader silently falls back to source parsing. It is easy to
/// reach without doing anything strange: empty a starter daily (which deletes
/// it), type a plain line, then pick a note from the link autocomplete. The
/// file is recreated from the buffer, so it never had the import, and the
/// insertion has no idea.
///
/// This is the write-side counterpart to a read-side guard that already
/// existed. [managedNoteSource] has guaranteed the import since notes could be
/// converted; the ordinary save path — the one every editor insertion goes
/// through — did not.
String withAnthorumImport(String path, String text) =>
    path.endsWith('.typ') ? withHelperImport(text) : text;

/// Repairs markdown-import artifacts that break Typst compilation — so a note's
/// metadata query stops failing (`metadata-query-failed` / "formatting couldn't
/// be read"). Conservative and idempotent: only rewrites the exact patterns the
/// vault audit found, never touching well-formed content.
String repairArticleTypst(String source) {
  var out = source;
  // Inline-function field access: a closing `]`/`)` immediately followed by
  // `.<letter>` (e.g. `#emph[confident guessing].Instead`) re-parses as member
  // access on the function. Insert a space after the dot so the period is prose.
  out = out.replaceAllMapped(
    RegExp(r'([\]\)])\.(\p{L}|_)', unicode: true),
    (m) => '${m[1]}. ${m[2]}',
  );
  // A content block `]` abutting `(` or `[` (e.g. `#link("u")[label](2024)`)
  // re-parses as a call/second-content on the function. Space them apart.
  // (Only `]` — never `)`, so legit `#link("u")[label]` call syntax is kept.)
  out = out.replaceAllMapped(RegExp(r'\]([(\[])'), (m) => '] ${m[1]}');
  // Bare `word@domain.tld` in prose parses as a Typst `@label` ref (e.g.
  // `20250001@uni.pt` -> `<uni.pt>` does not exist). Escape the `@` outside
  // quoted strings (mailto: URLs stay intact) and skip already-escaped `\@`.
  out = out.splitMapJoin(
    RegExp(r'"(?:\\.|[^"\\])*"'),
    onMatch: (m) => m[0]!,
    onNonMatch: (text) => text.replaceAllMapped(
      RegExp(r'(\w)@(\w[\w.-]*\.\w+)'),
      (m) => '${m[1]}\\@${m[2]}',
    ),
  );
  // An odd number of ``` fences (a markdown code block the importer never
  // closed) leaves everything after it inside a raw block — "unclosed raw
  // text" plus an expected-expression cascade through the whole article.
  // Close it at the end of the file. Counting line-leading fences only:
  // that is where markdown fences live, and inline backtick runs in prose
  // must not flip the parity.
  if (RegExp(r'^\s*```', multiLine: true).allMatches(out).length.isOdd) {
    out = '${out.trimRight()}\n```\n';
  }
  return out;
}

/// Omits the scanner-derived kind tag so rewritten headers match fresh notes;
/// [keepKindTag] reproduces headers written before that (merge recognises both).
String serializeNoteHeader(
  NoteMetadataDraft draft, {
  bool keepKindTag = false,
}) {
  final derived = _kindTag(draft.kind).map(normalizeTag).toSet();
  final tags = keepKindTag
      ? draft.tags
      : draft.tags
            .where((tag) => !derived.contains(normalizeTag(tag)))
            .toList();
  final fields = <String>[
    '  id: ${typstString(draft.id)},',
    '  title: ${typstString(draft.title)},',
    '  kind: ${typstString(draft.kind)},',
    '  date: ${draft.date == null || draft.date!.isEmpty ? 'none' : typstString(draft.date!)},',
    '  tags: ${_typstList(tags)},',
    '  aliases: ${_typstList(draft.aliases)},',
    '  project: ${draft.project == null || draft.project!.isEmpty ? 'none' : typstString(draft.project!)},',
    '  properties: ${_typstDictionary(draft.properties)},',
  ];
  return '#show: $helperName.note.with(\n${fields.join('\n')}\n)';
}

/// Migrates the legacy `properties["type"]` entity classifier into `kind`.
///
/// Historically "entities" (people/places/orgs) were modeled as notes with a
/// generic `kind: "note"` and a `properties["type"]` value carrying the real
/// classification. That's a duplicated classifier — this folds `type` into
/// `kind` (the single classifier going forward) and drops it from
/// `properties`. Only touches notes that are still on the generic `kind:
/// "note"` default with a non-empty `properties["type"]`; already-specific
/// kinds are left untouched so this is safe to run repeatedly (idempotent)

/// Removes the org-mode bookkeeping a Logseq export carries into a note:
/// `:LOGBOOK:` drawers with their `CLOCK:` records and state-change lines, and
/// the empty block every page trails.
///
/// Repairs notes imported before the converter learned to drop these — a
/// re-import cannot, because the wizard skips a source whose SHA is unchanged.
/// Returns [source] unchanged when there is nothing to strip, so it is
/// idempotent and safe to run repeatedly.
///
/// Matches by line shape rather than parsing the drawer, exactly like
/// `strip_logseq_noise` in the Rust converter: a real vault has orphan `:END:`
/// lines and unclosed openers, and a state machine would either leak those or
/// swallow real content past an unclosed opener. Only *trailing* empty bullets
/// go; an empty item between two others is deliberate spacing.
String stripLogseqNoise(String source) {
  final lines = source.split('\n');
  // A trailing newline leaves an empty final element. That is the terminator,
  // not a line — leaving it in blocked the trailing sweep below on every file
  // whose only noise was the empty end block.
  final endsWithNewline = lines.isNotEmpty && lines.last.isEmpty;
  if (endsWithNewline) lines.removeLast();

  // A CLOCK: record is the user's time tracking, not noise — the converter
  // captures it into properties("clocked") now. If any survives in this note
  // the drawer is left completely alone rather than deleted, because deleting
  // it is unrecoverable and this runs from a one-tap Settings action. Only
  // genuinely empty drawers are cleaned.
  final holdsTime = lines.any((line) => line.trim().startsWith('CLOCK:'));

  final kept = <String>[];
  var removed = 0;
  for (final line in lines) {
    final trimmed = line.trim();
    final isDrawer =
        trimmed == ':LOGBOOK:' ||
        trimmed == ':END:' ||
        trimmed.startsWith('- State "');
    if (!holdsTime && isDrawer) {
      removed++;
      continue;
    }
    kept.add(line);
  }

  // Trailing empty blocks, plus any blank lines tangled up with them. Blanks
  // alone never count as noise, so a file that merely ends in whitespace is
  // returned untouched.
  var pending = 0;
  while (kept.isNotEmpty) {
    final trimmed = kept.last.trim();
    if (trimmed == '-' || trimmed == '+' || trimmed == r'\-') {
      kept.removeLast();
      removed += 1 + pending;
      pending = 0;
      continue;
    }
    if (trimmed.isEmpty) {
      kept.removeLast();
      pending++;
      continue;
    }
    break;
  }
  // Put back any blanks that turned out not to precede an empty block.
  for (var i = 0; i < pending; i++) {
    kept.add('');
  }

  if (removed == 0) return source;
  return endsWithNewline ? '${kept.join('\n')}\n' : kept.join('\n');
}

/// and never clobbers a deliberately-set kind.
String migrateEntityTypeToKind(String source) {
  final call = _noteHeader(source);
  if (call == null) return source;
  final header = call.source;
  final kind = _field(header, 'kind') ?? 'note';
  final properties = _parseProperties(header);
  final type = properties['type'];
  if (kind != 'note' || type is! String || type.isEmpty) {
    return source;
  }
  // Two surgical edits, so every other header byte and property value (raw
  // Typst such as `datetime(...)` or `[content]`) stays as written.
  return removeNoteProperty(
    replaceNoteFields(source, {'kind': typstString(type)}),
    'type',
  );
}

/// The `[start, end)` byte range of a `"key": value` entry inside a
/// dictionary's source text (parens included), trimmed of any leading
/// whitespace/newline so callers can replace it without disturbing
/// formatting around it.
class _DictEntry {
  const _DictEntry(this.before, this.start, this.end, this.valueStart);

  /// The comma before the entry, or the `(` when it is the first one. Between
  /// it and [start] are only spaces and comments.
  final int before;

  /// Bounds of the whole `"key": value` entry.
  final int start;
  final int end;

  /// Where the value begins, for readers that want it without the key.
  final int valueStart;
}

/// Locates the top-level `"key": value` entry for [key] inside [dictSource]
/// (a full `(...)` dictionary literal). Anthorum writes quoted keys (see
/// [_typstDictionary]), but hand-edited Typst commonly uses bare identifier
/// keys (`status: "read"`), so both spellings match — otherwise a write
/// would append a duplicate key. Reuses [_splitTopLevel], the same
/// nesting-aware comma splitter [_parseProperties] already relies on to read
/// this shape, so strings/comments/nested `(...)`/`[...]` can't be mistaken
/// for a top-level boundary. Returns null if [key] isn't present, or if
/// [dictSource] is code that makes a dictionary (`("a": 1) + shared()`).
_DictEntry? _locateDictEntry(String dictSource, String key) {
  if (!_isDictLiteral(dictSource)) return null;
  final inner = dictSource.substring(1, dictSource.length - 1);
  final quotedPattern = RegExp(r'^(\s*)"((?:\\.|[^"\\])*)"\s*:', dotAll: true);
  final barePattern = RegExp(
    r'^(\s*)([\p{L}_][\p{L}\p{M}\p{N}_-]*)\s*:',
    unicode: true,
  );
  var offset = 1;
  for (final part in _splitTopLevel(inner)) {
    // A comment under the entry before is at the start of this part.
    final skipped = _skipTrivia(part, 0);
    final code = part.substring(skipped);
    final quoted = quotedPattern.firstMatch(code);
    final match = quoted ?? barePattern.firstMatch(code);
    if (match != null) {
      final rawKey = match.group(2)!;
      final decodedKey = quoted != null ? unescapeTypstString(rawKey) : rawKey;
      if (decodedKey == key) {
        var valueStart = skipped + match.end;
        while (valueStart < part.length &&
            _space(part.codeUnitAt(valueStart))) {
          valueStart++;
        }
        return _DictEntry(
          offset - 1,
          offset + skipped,
          offset + part.length,
          offset + valueStart,
        );
      }
    }
    offset += part.length + 1;
  }
  return null;
}

/// Surgically sets `properties[key] = value` inside a note header's
/// `properties: (...)` dictionary, leaving the rest of the header
/// (including comments/formatting on unrelated fields) untouched — unlike
/// [replaceNoteHeader], which regenerates the whole call.
String replaceNoteProperty(String source, String key, Object? value) {
  final call = _noteHeader(source);
  if (call == null) {
    throw StateError('No tylog.note header found');
  }
  final header = call.source;
  final encodedValue = _typstValue(value);
  final propsField = _locateTopLevelField(header, 'properties');
  if (propsField == null) {
    // Must go through the same separator-aware append as every other writer:
    // a blind splice before `)` drops the comma on a single-line header
    // (`kind: "note"  properties: (…)`), which is exactly the defect that made
    // 406 task calls unparseable. `_noteSource` only ever writes multi-line
    // headers today, so this is the latent half of that bug, not a live one.
    final newHeader = _appendCallField(
      header,
      'properties',
      '(${typstString(key)}: $encodedValue,)',
      allowed: writableNoteFields,
    );
    return source.replaceRange(call.start, call.end, newHeader);
  }
  final dictSource = header.substring(
    propsField.valueStart,
    propsField.valueEnd,
  );
  if (!_isDictLiteral(dictSource)) {
    throw StateError('Page properties must be a literal dictionary');
  }
  final entry = _locateDictEntry(dictSource, key);
  final String newDict;
  if (entry != null) {
    newDict = dictSource.replaceRange(
      entry.start,
      entry.end,
      '${typstString(key)}: $encodedValue',
    );
  } else {
    newDict = _appendDictEntry(dictSource, key, encodedValue, keepLayout: true);
  }
  final newHeader = header.replaceRange(
    propsField.valueStart,
    propsField.valueEnd,
    newDict,
  );
  return source.replaceRange(call.start, call.end, newHeader);
}

/// The names of the header's properties, as they are spelled.
List<String> notePropertyKeys(String source) {
  final call = _noteHeader(source);
  return call == null ? const [] : [..._parseProperties(call.source).keys];
}

/// Removes a property entry without reserializing unrelated header values. A
/// property that code makes (`(a: 1) + shared()`) can not be taken out.
String removeNoteProperty(String source, String key) {
  final call = _noteHeader(source);
  if (call == null) throw StateError('No tylog.note header found');
  final header = call.source;
  final props = _locateTopLevelField(header, 'properties');
  if (props == null) return source;
  final dict = header.substring(props.valueStart, props.valueEnd);
  final entry = _locateDictEntry(dict, key);
  if (entry == null) {
    if (_isDictLiteral(dict) || !_parseProperties(header).containsKey(key)) {
      return source;
    }
    throw StateError('Page properties must be a literal dictionary');
  }
  // The entry's range ends at the next top-level comma, or at the `)`.
  var start = entry.start;
  var end = entry.end;
  var lead = start;
  while (lead > 1 && _space(dict.codeUnitAt(lead - 1))) {
    lead--;
  }
  if (end < dict.length && dict[end] == ',') {
    end++;
    var next = end;
    while (next < dict.length && _space(dict.codeUnitAt(next))) {
      next++;
    }
    if (dict[next] == ')' || dict.substring(end, next).contains('\n')) {
      // Last entry, or one entry per line: its own line break goes with it.
      start = lead;
    } else {
      // Same line: the space that separated it from the next one goes.
      end = next;
    }
  } else {
    // No comma after it: the comma before it goes, so the dictionary ends
    // the way it did. Trailing space before `)` is not part of the entry.
    var valueEnd = end;
    while (valueEnd > start && _space(dict.codeUnitAt(valueEnd - 1))) {
      valueEnd--;
    }
    end = valueEnd;
    start = entry.before > 0 ? entry.before : lead;
  }
  if (dict.substring(entry.before + 1, entry.start).trim().isNotEmpty) {
    // A comment stands before the entry. It stays, and so does its line break,
    // or it would take in what follows; the comma before it does no harm.
    start = RegExp(r'[ \t]*\r?\n').matchAsPrefix(dict, end) != null
        ? lead
        : entry.start;
  }
  final removed = _dictWithEntries(dict.replaceRange(start, end, ''));
  final updated = header.replaceRange(
    props.valueStart,
    props.valueEnd,
    removed,
  );
  return source.replaceRange(call.start, call.end, updated);
}

/// [source] with its detail [key] set to [value] (null takes it away) where the
/// page has it: in the `name:: value` lines of the text, else in the header.
/// Never in both: the header wins when the page is read, so the line on the
/// page would say something else than Details. Where the two differ already, the
/// line was never shown: then only the header changes. [path] is the page's: it says
/// which lines are read ([_detailsAtTopOnly]).
String replaceDetail(
  String source,
  String key,
  Object? value, {
  String path = '',
}) {
  if (value != null && headerDetailDiffers(source, key, path: path)) {
    return replaceNoteProperty(source, key, value);
  }
  if (replaceBodyDetail(source, key, value, path: path) case final changed?) {
    return _noteHeader(changed) == null
        ? changed
        : removeNoteProperty(changed, key);
  }
  return value == null
      ? removeNoteProperty(source, key)
      : replaceNoteProperty(source, key, value);
}

/// Whether the header of [source] gives the detail [key] another value than the
/// lines of its text.
bool headerDetailDiffers(String source, String key, {String path = ''}) {
  if (_noteHeader(source) == null) return false;
  String read(String source) =>
      jsonEncode(scanNote(path, source).properties[key]);
  final text = removeNoteProperty(source, key);
  return text != source &&
      bodyDetailKeys(text, path: path).contains(key) &&
      read(source) != read(text);
}

/// [source] with its lines `key:: …` changed to say [value], a text or several
/// (null takes them away). A line whose value stays is not touched. Null when
/// the page has no such line, or a line can't hold the value.
String? replaceBodyDetail(
  String source,
  String key,
  Object? value, {
  String path = '',
}) {
  final header = _noteHeader(source);
  final start = header?.end ?? 0;
  final lines = source.substring(start).split('\n');
  String read(String value) => _wikiTitle(unescapeMarkup(value).trim());
  // One link alone reads as its text or its page.
  String typed(String item) =>
      read(parsePropertyLine('$key:: $item')?.value ?? item);
  // Two links with one text can lead to different places.
  bool says(String line, String now, String item) =>
      typed(item) == now &&
      (typed(item) == read(item) || line.contains(_detailText(item.trim())));
  final all = [
    for (final (i, parsed) in _detailLines(
      lines,
      topOnly: _detailsAtTopOnly(path, header?.source),
    ))
      if (parsed.key == key) (i, read(parsed.value)),
  ];
  if (all.isEmpty) return null;
  // Of a detail with one text only the first line counts.
  final held = value != null && _oneTextDetails.contains(key)
      ? all.take(1).toList()
      : all;
  final wanted = <String>[];
  for (final item in value is List ? value : [?value]) {
    if (item is! String) return null;
    final back = parsePropertyLine('$key:: ${_detailText(item)}');
    if (item.contains('\n') ||
        back == null ||
        back.value.isEmpty ||
        read(back.value) != typed(item)) {
      return null;
    }
    wanted.add(item);
  }
  final changed = <int>[];
  for (final (i, now) in held) {
    final same = wanted.indexWhere((item) => says(lines[i], now, item));
    same < 0 ? changed.add(i) : wanted.removeAt(same);
  }
  String line(String like, String value) =>
      '${like.substring(0, like.indexOf('::'))}:: ${_detailText(value)}';
  // New values go into the lines that lost theirs, the rest below the last one.
  final gone = <int>[];
  for (final i in changed) {
    if (wanted.isEmpty) {
      gone.add(i);
    } else {
      lines[i] = line(lines[i], wanted.removeAt(0));
    }
  }
  final last = held.last.$1;
  lines.insertAll(last + 1, [
    for (final item in wanted) line(lines[last], item),
  ]);
  for (final i in gone.reversed) {
    lines.removeAt(i);
  }
  return source.substring(0, start) + lines.join('\n');
}

/// [value] as a detail line of a page's text has it; a link stays a link, also
/// between other words.
String _detailText(String value) => value.splitMapJoin(
  _detailLink,
  onMatch: _linkText,
  onNonMatch: escapeMarkup,
);

/// The link [m] as Typst can compile it: `[[id|C#]]` alone would break the page.
/// A target that is markup itself makes the whole link text.
String _linkText(Match m) {
  final link = m[0]!;
  if (m[3] case final target? when !_plainMarkup(target)) {
    return escapeMarkup(link);
  }
  final label = m[2] ?? m[4] ?? m[5];
  if (label == null || _plainMarkup(label)) return link;
  final end = m[3] == null ? ']' : ']]';
  return link.substring(0, link.length - end.length - label.length) +
      escapeMarkup(unescapeMarkup(label)) +
      end;
}

/// Whether [text] stands for itself in Typst. A `_` or `*` inside a word does.
bool _plainMarkup(String text) {
  final rest = text.replaceAll(_markInWord, '');
  return escapeMarkup(rest) == rest;
}

final _markInWord = RegExp('(?<=[A-Za-z0-9])[_*](?=[A-Za-z0-9])');

final _detailLink = RegExp(
  '$_refNoteSrc|$_wikiSrc|'
  // Text with a bracket or a markup call of its own is not read as a link.
  r'#link\("(?:[^"\\]|\\.)*"\)(?:\[((?:[^\[\]\\\n]|\\.)*)\]|(?!\[))',
);

/// [source] without [names] in its `alias::` lines; a line left empty goes.
String removeBodyAliases(
  String source,
  Set<String> names, {
  String path = '',
}) =>
    _removeBodyNames(source, const {'alias', 'aliases'}, names.contains, path);

/// [dict], or an empty dictionary when nothing but comments is left in it:
/// `()` is an empty array in Typst.
String _dictWithEntries(String dict) {
  final inner = dict.substring(1, dict.length - 1);
  if (_withoutComments(inner).trim().isNotEmpty) return dict;
  return inner.trim().isEmpty ? '(:)' : '(:$inner)';
}

/// Parses the `properties: (...)` dictionary out of a `tylog.note.with(...)`
/// header's source text. Keys are always quoted strings (see
/// [_typstDictionary]); values are decoded when they're strings, numbers,
/// booleans, `none`, or unambiguous string arrays. Other values are kept as
/// their raw Typst source text.
Map<String, Object?> _parseProperties(String callSource) {
  final field = _locateTopLevelField(callSource, 'properties');
  if (field == null) return const {};
  final value = callSource.substring(field.valueStart, field.valueEnd).trim();
  if (!value.startsWith('(') || !value.endsWith(')')) return const {};
  final inner = value.substring(1, value.length - 1).trim();
  if (inner.isEmpty || inner == ':') return const {};
  // Typst allows a bare identifier as a dictionary key, and hand-written and
  // imported headers use it: `properties: (type: "person",)`. Reading only
  // quoted keys made those properties invisible — which silently disabled
  // `migrateEntityTypeToKind` on exactly the notes it exists to fix, and let
  // `replaceNoteHeader` drop the key on the next write. `_locateDictEntry`
  // already accepts both forms; this is the reader catching up.
  final entryKeyValue = RegExp(
    r'^\s*(?:"((?:\\.|[^"\\])*)"|([\p{L}_][\p{L}\p{M}\p{N}_-]*))\s*:\s*(.*)$',
    dotAll: true,
    unicode: true,
  );
  final result = <String, Object?>{};
  for (final entry in _splitTopLevel(_withoutComments(inner))) {
    if (entry.trim().isEmpty) continue;
    final match = entryKeyValue.firstMatch(entry);
    if (match == null) continue;
    final key = unescapeTypstString(match.group(1) ?? match.group(2)!);
    final raw = match.group(3)!.trim();
    if (key == 'part_of' && raw.startsWith('(') && raw.endsWith(')')) {
      result[key] = _splitTopLevel(raw.substring(1, raw.length - 1))
          .where((item) => item.trim().isNotEmpty)
          .map(_parsePropertyValue)
          .whereType<String>()
          .toList();
    } else {
      if (raw.startsWith('(') && raw.endsWith(')')) {
        final inside = raw.substring(1, raw.length - 1).trim();
        final items = _splitTopLevel(
          inside,
        ).where((item) => item.trim().isNotEmpty).toList();
        final stringLiteral = RegExp(r'^"(?:\\.|[^"\\])*"$');
        if (inside.isEmpty ||
            ((items.length >= 2 || inside.endsWith(',')) &&
                items.every((item) => stringLiteral.hasMatch(item.trim())))) {
          result[key] = items.map(_parsePropertyValue).cast<String>().toList();
          continue;
        }
      }
      result[key] = _parsePropertyValue(raw);
    }
  }
  return result;
}

/// Splits a Typst argument/dictionary body on top-level commas, skipping
/// commas nested inside strings, raw blocks, comments, or `(...)`/`[...]`.
List<String> _splitTopLevel(String source) {
  final parts = <String>[];
  var depth = 0;
  var start = 0;
  var i = 0;
  while (i < source.length) {
    if (source.startsWith('//', i)) {
      final nl = source.indexOf('\n', i);
      i = nl < 0 ? source.length : nl;
      continue;
    }
    if (source.startsWith('/*', i)) {
      i = _skipBlockComment(source, i);
      continue;
    }
    final code = source.codeUnitAt(i);
    if (code == 34) {
      i = _skipString(source, i);
      continue;
    }
    if (code == 96) {
      i = _skipRaw(source, i);
      continue;
    }
    if (code == 40 || code == 91) {
      depth++;
      i++;
      continue;
    }
    if (code == 41 || code == 93) {
      depth--;
      i++;
      continue;
    }
    if (code == 44 && depth == 0) {
      parts.add(source.substring(start, i));
      i++;
      start = i;
      continue;
    }
    i++;
  }
  if (start < source.length) parts.add(source.substring(start));
  return parts;
}

Object? _parsePropertyValue(String raw) {
  final trimmed = raw.trim();
  if (trimmed == 'none') return null;
  if (trimmed == 'true') return true;
  if (trimmed == 'false') return false;
  final quoted = RegExp(r'^"((?:\\.|[^"\\])*)"$').firstMatch(trimmed);
  if (quoted != null) {
    return unescapeTypstString(quoted.group(1)!);
  }
  final number = num.tryParse(trimmed);
  if (number != null) return number;
  return trimmed;
}
