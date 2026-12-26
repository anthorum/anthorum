part of '../scanner.dart';

class RefNoteCall {
  const RefNoteCall({
    required this.start,
    required this.end,
    required this.target,
    required this.args,
    required this.labelStart,
    required this.labelEnd,
  });
  final int start; // `#` of the call
  final int end; // after the closing `]` (or `)` when there is no label)
  final String
  target; // first argument, `\\` and `\"` decoded; other escapes kept as written
  final String
  args; // source between that string and the call's closing `)`: '' or e.g. `, heading: "H"`
  final int? labelStart,
      labelEnd; // inside the brackets; null when the call has no `[..]`
}

/// [source] with raw spans, comments and header bookkeeping strings blanked
/// to spaces (same length), so offsets of `[[..]]` found in it are offsets in
/// [source] and code samples are not links.
String linkMarkupText(String source) => _markupText(source);

/// End of the raw text whose first backtick is at [start].
int typstRawEnd(String source, int start) => _skipRaw(source, start);

/// End of the comment that starts at [start], or null when none does.
int? typstCommentEnd(String source, int start) {
  if (source.startsWith('/*', start)) return _skipBlockComment(source, start);
  if (!source.startsWith('//', start) || _isUrlSlash(source, start)) {
    return null;
  }
  final end = source.indexOf('\n', start);
  return end < 0 ? source.length : end;
}

/// `#tylog.ref-note("...")` calls in markup (not in raw spans or comments), in source order.
List<RefNoteCall> refNoteCalls(String source) {
  final calls = <RefNoteCall>[];
  for (final call in locateTypstCalls(
    source,
    names: const {'tylog.ref-note'},
  )) {
    final parsed = _refNoteCall(source, call.start, source.length);
    if (parsed != null) calls.add(parsed);
  }
  return calls;
}

/// The same shape of call found INSIDE raw spans (`` `..` ``, fenced blocks) and comments (`//`, `/* */`).
/// Offsets are into [source]. A raw span is not nested: the call must be written out in it.
List<RefNoteCall> rawRefNoteCalls(String source) {
  final calls = <RefNoteCall>[];
  var i = 0;
  while (i < source.length) {
    if (source.codeUnitAt(i) == 92) {
      i += 2;
      continue;
    }
    final start = i;
    if (source.startsWith('//', i) && !_isUrlSlash(source, i)) {
      i = source.indexOf('\n', i);
      if (i < 0) i = source.length;
    } else if (source.startsWith('/*', i)) {
      i = _skipBlockComment(source, i);
    } else if (source.codeUnitAt(i) == 96) {
      i = _skipRaw(source, i);
    } else {
      i++;
      continue;
    }
    for (final match in _refNotePattern.allMatches(
      source.substring(start, i),
    )) {
      final call = _refNoteCall(source, start + match.start, i);
      if (call != null) calls.add(call);
    }
  }
  return calls;
}

final _refNotePattern = RegExp(
  r'#(?:tylog|anthorum)\.ref-note\(\s*"((?:\\.|[^"\\])*)"',
);

RefNoteCall? _refNoteCall(String source, int start, int limit) {
  final text = source.substring(start, limit);
  final match = _refNotePattern.matchAsPrefix(text);
  if (match == null) return null;
  final open = source.indexOf('(', start);
  final parenEnd = _balancedEnd(text, open - start);
  if (parenEnd == null) return null;
  final argsEnd = start + parenEnd;
  var label = argsEnd;
  while (label < limit && _space(source.codeUnitAt(label))) {
    label++;
  }
  int? labelStart;
  int? labelEnd;
  var end = argsEnd;
  if (label < limit && source.codeUnitAt(label) == 91) {
    var depth = 1;
    var i = label + 1;
    while (i < limit && depth > 0) {
      final code = source.codeUnitAt(i++);
      if (code == 92) {
        i++;
      } else if (code == 91) {
        depth++;
      } else if (code == 93) {
        depth--;
      }
    }
    if (depth == 0) {
      labelStart = label + 1;
      labelEnd = i - 1;
      end = i;
    }
  }
  return RefNoteCall(
    start: start,
    end: end,
    target: match[1]!.replaceAllMapped(RegExp(r'\\([\\"])'), (m) => m[1]!),
    args: source.substring(start + match.end, argsEnd - 1),
    labelStart: labelStart,
    labelEnd: labelEnd,
  );
}

String foldPageName(String s) => unorm
    .nfkd(s)
    .replaceAll(RegExp(r'\p{M}', unicode: true), '')
    .toLowerCase()
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

NoteRef? findExistingPage(Iterable<NoteRef> notes, String name) {
  final folded = foldPageName(name);
  if (folded.isEmpty) return null;
  // A page's own title or stem outranks another page's alias ("Lighting" vs
  // "Lighting and Color" aliased "lighting").
  final named = <String, NoteRef>{};
  final aliased = <String, NoteRef>{};
  for (final note in notes) {
    final stem = note.path.split('/').last.replaceFirst(_typExtension, '');
    if (foldPageName(note.title) == folded || foldPageName(stem) == folded) {
      named[note.path] = note;
    } else if (note.aliases.any((alias) => foldPageName(alias) == folded)) {
      aliased[note.path] = note;
    }
  }
  if (named.isNotEmpty) return named.length == 1 ? named.values.single : null;
  return aliased.length == 1 ? aliased.values.single : null;
}

enum LinkResolutionStatus { resolved, unresolved, ambiguous }

class LinkResolution {
  const LinkResolution({
    required this.target,
    required this.status,
    this.path,
    this.candidates = const [],
  });

  final String target;
  final LinkResolutionStatus status;
  final String? path;
  final List<String> candidates;
}

class LinkResolver {
  LinkResolver(Iterable<NoteRef> notes) {
    for (final note in notes) {
      _add(_ids, note.id, note.path);
      _add(_titles, note.title, note.path);
      _add(
        _stems,
        note.path.split('/').last.replaceFirst(_typExtension, ''),
        note.path,
      );
      for (final alias in note.aliases) {
        _add(_aliases, alias, note.path);
      }
    }
  }

  final _ids = <String, Set<String>>{};
  final _aliases = <String, Set<String>>{};
  final _titles = <String, Set<String>>{};
  final _stems = <String, Set<String>>{};

  LinkResolution resolve(String target) {
    for (final map in [_ids, _aliases, _titles, _stems]) {
      final candidates = map[target];
      if (candidates != null) return _resolveCandidates(target, candidates);
    }
    return LinkResolution(
      target: target,
      status: LinkResolutionStatus.unresolved,
    );
  }
}

String? resolveLinkPath(VaultIndex index, String target) {
  final resolved = LinkResolver(index.notes).resolve(target);
  return resolved.status == LinkResolutionStatus.resolved
      ? resolved.path
      : null;
}

LinkResolution resolveLink(VaultIndex index, String target) =>
    LinkResolver(index.notes).resolve(target);

/// Other vault notes [note] plausibly relates to, found by matching its
/// own tags/citations/string properties against the same exact-match
/// id/alias/title/stem maps [LinkResolver] already uses to resolve
/// `#tylog.ref-note(...)` targets. No fuzzy matching.
///
/// Pass [resolver] to reuse one across many notes — building it is O(vault), so
/// calling this in a loop without it is quadratic. [suggestLinkTargetsForNotes]
/// does that for you and is what batch callers should use.
List<String> suggestLinkTargets(
  NoteRef note,
  VaultIndex index, {
  LinkResolver? shared,
}) {
  final resolver = shared ?? LinkResolver(index.notes);
  final candidates = <String>{
    ...note.tags,
    ...note.citations,
    for (final value in note.properties.values)
      if (value is String)
        value
      else if (value is List)
        ...value.whereType<String>(),
  };
  final targets = <String>{};
  for (final candidate in candidates) {
    final resolved = resolver.resolve(candidate);
    if (resolved.status == LinkResolutionStatus.resolved &&
        resolved.path != note.path) {
      targets.add(resolved.path!);
    }
  }
  return targets.toList()..sort();
}

/// [suggestLinkTargets] for many notes, sharing one [LinkResolver].
///
/// Batch callers must use this rather than looping: the resolver is O(vault) to
/// build, so a per-note loop is quadratic — Relink vault over ~1700 articles was
/// tens of seconds of frozen UI before this existed. Returns note path → targets.
Map<String, List<String>> suggestLinkTargetsForNotes(
  Iterable<NoteRef> notes,
  VaultIndex index,
) {
  final shared = LinkResolver(index.notes);
  return {
    for (final note in notes)
      note.path: suggestLinkTargets(note, index, shared: shared),
  };
}

void _add(Map<String, Set<String>> map, String key, String path) {
  if (key.isNotEmpty) map.putIfAbsent(key, () => {}).add(path);
}

LinkResolution _resolveCandidates(String target, Set<String> candidates) {
  final sorted = candidates.toList()..sort();
  if (sorted.length == 1) {
    return LinkResolution(
      target: target,
      status: LinkResolutionStatus.resolved,
      path: sorted.first,
      candidates: sorted,
    );
  }
  return LinkResolution(
    target: target,
    status: LinkResolutionStatus.ambiguous,
    candidates: sorted,
  );
}
