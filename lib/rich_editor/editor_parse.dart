part of '../rich_editor.dart';

AnthorumBlock _parseBlock(ControlledBlock block, String separator, int index) {
  final source = block.source;
  final trimmed = source.trimLeft();
  final id = 'block-$index-${source.hashCode}';
  if (block.kind == ControlledBlockKind.task) {
    final taskId = taskField(source, 'id');
    final taskText = taskField(source, 'text');
    if (taskId != null && taskText != null) {
      final glyph = switch (taskField(source, 'status')) {
        'doing' => taskDoingGlyph,
        'done' => taskCheckedGlyph,
        'cancelled' => taskCancelledGlyph,
        _ => taskUncheckedGlyph,
      };
      return AnthorumBlock(
        id: id,
        style: AnthorumBlockStyle.taskLine,
        parts: [AnthorumInline.text('$glyph $taskText')],
        originalSource: source,
        separator: separator,
      );
    }
    return AnthorumBlock(
      id: id,
      style: AnthorumBlockStyle.protected,
      parts: const [],
      originalSource: source,
      separator: separator,
      protectedLabel: 'Task: ${controlledBlockPreview(block)}',
    );
  }
  if (block.kind == ControlledBlockKind.table ||
      block.kind == ControlledBlockKind.equation ||
      block.kind == ControlledBlockKind.raw) {
    return AnthorumBlock(
      id: id,
      style: AnthorumBlockStyle.protected,
      parts: const [],
      originalSource: source,
      separator: separator,
      protectedLabel: switch (block.kind) {
        ControlledBlockKind.table => 'Table',
        ControlledBlockKind.equation => 'Equation',
        _ => 'Custom Typst',
      },
    );
  }

  if (habitsFence.stringMatch(source)?.length == source.trimRight().length) {
    return AnthorumBlock(
      id: id,
      style: AnthorumBlockStyle.protected,
      parts: const [],
      originalSource: source,
      separator: separator,
      protectedLabel: 'Habits',
    );
  }

  var style = AnthorumBlockStyle.paragraph;
  // Leading paragraph whitespace is editable indentation and must survive
  // validation just like the indentation before list glyphs.
  var body = source;
  var headingLevel = 1;
  if (block.kind == ControlledBlockKind.heading) {
    style = AnthorumBlockStyle.heading;
    final marker = RegExp(r'^=+').firstMatch(trimmed)!.group(0)!;
    headingLevel = marker.length;
    body = trimmed.replaceFirst(RegExp(r'^=+\s*'), '');
  } else if (block.kind == ControlledBlockKind.list) {
    // Block style drives the toolbar state only; the glyph is decided per line
    // below, because a Logseq export routinely mixes `-` and `+` inside one
    // block and the first line does not speak for the rest.
    style = RegExp(r'^(?:\d+\. |\+ )').hasMatch(trimmed)
        ? AnthorumBlockStyle.numberedList
        : AnthorumBlockStyle.bulletList;
    var number = 1;
    // Indent is content: it is what makes a Typst list nest. Keep it in front
    // of the glyph so the serializer can put the `- `/`+ ` back where it was —
    // stripping it here is what used to turn `  - b` into `- - b` on save.
    // Read from `source`, not `trimmed`: a block may now start on an indented
    // line (a plain bullet following a list-item task).
    //
    // A line with no marker is a *continuation* of the item above it — a
    // Logseq block is often several lines long. Leaving it glyph-less is what
    // makes the round-trip work: glyph presence now means marker presence, so
    // the serializer adds a marker back to exactly the lines that had one.
    // Previously the marker was optional on both sides, so every wrapped line
    // grew a bullet it never had (6152 lines across 457 imported notes).
    body = mapLinesOutsideMath(source, (line) {
      final marker = _listMarker.firstMatch(line);
      if (marker == null) return line;
      final indent = marker.group(1)!;
      final content = line.substring(marker.end);
      final ordered = marker.group(2) == '+' || marker.group(3) != null;
      return ordered ? '$indent${number++}. $content' : '$indent• $content';
    });
  }
  final parts = _parseInline(body);
  if (parts == null) {
    return AnthorumBlock(
      id: id,
      style: AnthorumBlockStyle.protected,
      parts: const [],
      originalSource: source,
      separator: separator,
      protectedLabel: 'Custom Typst',
    );
  }
  // A paragraph that is one code fence is drawn as a scrolling code block, so
  // it is protected like a table: its bytes are kept, edits go through the tap
  // dialog (W67.C-14).
  if (style == AnthorumBlockStyle.paragraph &&
      parts.length == 1 &&
      !parts.first.isAtom &&
      parts.first.style.fence >= 3 &&
      source.trimLeft().startsWith('```')) {
    return AnthorumBlock(
      id: id,
      style: AnthorumBlockStyle.protected,
      parts: const [],
      originalSource: source,
      separator: separator,
      protectedLabel: 'Code',
    );
  }
  for (var i = 0; i < parts.length; i++) {
    final part = parts[i];
    if (part.isAtom && _imageAtomPath(part.source!) != null) {
      parts[i] = AnthorumInline.atom(
        source: part.source,
        label: part.label,
        id: '$id-${part.id}',
      );
    }
  }
  return AnthorumBlock(
    id: id,
    style: style,
    parts: parts,
    originalSource: source,
    separator: separator,
    headingLevel: headingLevel,
  );
}

/// Pragmatic email matcher (not full RFC 5322): a local part, `@`, a dotted
/// domain with a 2+ letter TLD. Shared by parse-time and type-time detection.
final _emailPattern = RegExp(
  r'[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}',
);

/// A character allowed in an email local part — used to find the true start of
/// an address so detection never begins mid-token.
bool _emailLocalChar(int c) =>
    (c >= 48 && c <= 57) ||
    (c >= 65 && c <= 90) ||
    (c >= 97 && c <= 122) ||
    c == 46 || // .
    c == 95 || // _
    c == 37 || // %
    c == 43 || // +
    c == 45; // -

/// Whether [c] ends a token such that a following `@key` is a Typst citation
/// (start-of-line, whitespace, `[`, or `(`).
bool _citationBreakBefore(int c) =>
    c == 32 || c == 9 || c == 10 || c == 13 || c == 91 || c == 40;

/// The Typst source for a bare email rendered as a clickable mailto link chip.
String mailtoLinkSource(String address) =>
    '#link("mailto:$address")[${address.replaceAll('@', r'\@')}]';

/// The character at [i] that must be written back as it is, and where its
/// writing ends: an escape, the `\` that ends a line or the page, the `<` of a
/// label, a `~` (a space that keeps two words together) or the first `/` of a
/// comment. Null when it is an ordinary character.
(String, int)? _keptWriting(String source, int i) {
  final code = source.codeUnitAt(i);
  if (code == 60) {
    return _labelPattern.matchAsPrefix(source, i) == null ? null : ('<', i + 1);
  }
  if (code == 126) return ('~', i + 1);
  if (code == 47 && source.startsWith('//', i)) return ('/', i + 1);
  if (code != 92) return null;
  if (i + 1 == source.length) return (r'\', i + 1);
  final point = _codePointEscape.matchAsPrefix(source, i);
  if (point != null) {
    final value = int.tryParse(point[1]!, radix: 16) ?? 0;
    // Not a control character, half a pair, or the editor's own object mark.
    if (value >= 0x20 &&
        value <= 0x10FFFF &&
        value != 0xFFFC &&
        !(value >= 0xD800 && value <= 0xDFFF)) {
      return (String.fromCharCode(value), point.end);
    }
  }
  final next = String.fromCharCode(source.substring(i + 1).runes.first);
  return (next, i + 1 + next.length);
}

/// How [character] is written when the user types it.
String _typedMarkup(String character) =>
    character == '~' ? r'\~' : escapeMarkup(character);

final _codePointEscape = RegExp(r'\\u\{([0-9a-fA-F]{1,6})\}');
final _labelPattern = RegExp(
  r'<[\p{L}\p{N}_][\p{L}\p{N}_.:-]*>',
  unicode: true,
);

/// Where the block comment that starts at [start] ends (they nest), or null.
int? _commentEnd(String source, int start) {
  var depth = 0;
  for (var i = start; i + 1 < source.length; i++) {
    if (source.startsWith('/*', i)) {
      depth++;
      i++;
    } else if (source.startsWith('*/', i)) {
      i++;
      if (--depth == 0) return i + 1;
    }
  }
  return null;
}

/// The characters Typst takes into a bare address. A `#` that starts a call
/// is a mark right after the address.
final _urlPattern = RegExp(
  r"https?://(?:[0-9A-Za-z!%&*+,\-./:;=?@_~'()]|#(?![A-Za-z][\w.-]*[\[(]))+",
);

/// Where the bare web address that starts at [i] ends, or null.
int? _urlEnd(String source, int i) {
  if (source.codeUnitAt(i) != 104) return null;
  final match = _urlPattern.matchAsPrefix(source, i);
  if (match == null) return null;
  var open = 0;
  for (var at = i; at < match.end; at++) {
    final code = source.codeUnitAt(at);
    if (code == 40) open++;
    // The bracket around the address is not part of it.
    if (code == 41 && --open < 0) return at;
  }
  return match.end;
}

final _wordCharacter = RegExp(
  r'(?![\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}])'
  r'[\p{Alphabetic}\p{N}]',
  unicode: true,
);

/// Typst reads `_` and `*` between two letters or digits as a character, not
/// as a mark: `file_name`, `2*3`.
bool _inWord(String source, int i) =>
    i > 0 &&
    i + 1 < source.length &&
    _wordCharacter.hasMatch(source[i - 1]) &&
    _wordCharacter.hasMatch(source[i + 1]);

List<AnthorumInline>? _parseInline(
  String source, {
  AnthorumInlineStyle inherited = const AnthorumInlineStyle(),
}) {
  final parts = <AnthorumInline>[];
  final plain = StringBuffer();
  var atom = 0;
  void flush() {
    if (plain.isEmpty) return;
    parts.add(AnthorumInline.text(plain.toString(), style: inherited));
    plain.clear();
  }

  for (var i = 0; i < source.length;) {
    final kept = _keptWriting(source, i);
    if (kept != null) {
      final (text, end) = kept;
      final written = source.substring(i, end);
      if (written != '/' && _typedMarkup(text) == written) {
        plain.write(text);
      } else {
        flush();
        parts.add(
          AnthorumInline.text(
            text,
            style: inherited.copyWith(written: written),
          ),
        );
      }
      i = end;
      continue;
    }
    // A block comment stays whole: nothing in it is markup.
    if (source.startsWith('/*', i) && (i == 0 || source[i - 1] != '/')) {
      final end = _commentEnd(source, i);
      if (end == null) {
        plain.write('/*');
        i += 2;
        continue;
      }
      flush();
      parts.add(
        AnthorumInline.atom(
          source: source.substring(i, end),
          label: 'Comment',
          id: 'atom-${source.hashCode}-${atom++}',
        ),
      );
      i = end;
      continue;
    }
    // Nothing in a web address is markup.
    if (_urlEnd(source, i) case final end?) {
      plain.write(source.substring(i, end));
      i = end;
      continue;
    }
    // A formula is one part: nothing in it is markup (`_` is an index).
    if (source.startsWith(r'$$', i)) {
      plain.write(r'$$');
      i += 2;
      continue;
    }
    if (source.codeUnitAt(i) == 36) {
      final end = mathEnd(source, i);
      if (end != null) {
        final raw = source.substring(i, end);
        flush();
        parts.add(
          AnthorumInline.atom(
            source: raw,
            label: mathText(raw),
            id: 'atom-${source.hashCode}-${atom++}',
          ),
        );
        i = end;
        continue;
      }
    }
    final styled =
        <(String, AnthorumInlineStyle Function(AnthorumInlineStyle))>[
          ('#strong[', (s) => s.copyWith(bold: true)),
          ('#emph[', (s) => s.copyWith(italic: true)),
          ('#strike[', (s) => s.copyWith(strike: true)),
          ('#underline[', (s) => s.copyWith(underline: true)),
        ];
    var consumedStyle = false;
    for (final entry in styled) {
      if (!source.startsWith(entry.$1, i)) continue;
      final open = i + entry.$1.length - 1;
      final close = _squareEnd(source, open);
      if (close == null) return null;
      final nested = _parseInline(
        source.substring(open + 1, close - 1),
        inherited: entry.$2(inherited),
      );
      if (nested == null) return null;
      flush();
      parts.addAll(nested);
      i = close;
      consumedStyle = true;
      break;
    }
    if (consumedStyle) continue;

    final delimiter = source[i];
    if ((delimiter == '*' || delimiter == '_') && !_inWord(source, i)) {
      final close = _unescapedIndexOf(source, delimiter, i + 1);
      if (close > i + 1) {
        final nested = _parseInline(
          source.substring(i + 1, close),
          inherited: inherited.copyWith(
            bold: inherited.bold || delimiter == '*',
            italic: inherited.italic || delimiter == '_',
          ),
        );
        if (nested == null) return null;
        flush();
        parts.addAll(nested);
        i = close + 1;
        continue;
      }
    }

    if (delimiter == '`') {
      // Raw Typst content: literal, no recursive markup parsing inside. A
      // run of 3+ backticks is a code fence closed by the same run.
      final run = source.startsWith('```', i) ? 3 : 1;
      final close = source.indexOf('`' * run, i + run);
      if (close >= i + run) {
        flush();
        parts.add(
          AnthorumInline.text(
            source.substring(i + run, close),
            style: inherited.copyWith(mono: true, fence: run),
          ),
        );
        i = close + run;
        continue;
      }
    }

    final highlightMatch = _tryParseHighlight(source, i, inherited);
    if (highlightMatch != null) {
      flush();
      parts.addAll(highlightMatch.$2);
      i = highlightMatch.$1;
      continue;
    }

    // Bare email -> a clickable mailto link chip. Detected only at a true
    // local-part boundary so we grab the whole address (and never a fragment
    // of a longer token). A bare `@domain` in Typst is a dangling reference —
    // this is why unescaped emails used to split into a broken chip.
    if (i == 0 || !_emailLocalChar(source.codeUnitAt(i - 1))) {
      final email = _emailPattern.matchAsPrefix(source, i);
      if (email != null) {
        final address = email.group(0)!;
        flush();
        parts.add(
          AnthorumInline.atom(
            source: mailtoLinkSource(address),
            label: address,
            id: 'atom-${source.hashCode}-${atom++}',
          ),
        );
        i = email.end;
        continue;
      }
    }

    // The label part accepts `\]` and one level of nesting. `[^\]]*` stopped at
    // the first `]` whatever preceded it, so a label like
    // `[... \[2026 Edition\]]` matched only half of itself and left a stray
    // `]` behind — the round-trip guard then saw a mismatch and silently
    // reverted the user's edit. Three such labels in the vault, in two notes:
    // escaped brackets from the importer, and one real `#link(...)[#link(...)[…]]`.
    // A full stop or colon after `@key` ends the sentence, not the key.
    final atomMatch = RegExp(
      r'^(#(?:link|(?:tylog|anthorum)\.(?:ref-note|date-ref|attachment))\([^\n]*?\)'
      r'\[(?:\\.|[^\[\]]|\[(?:\\.|[^\[\]])*\])*\]'
      r'|#(?:tylog|anthorum)\.tag\("(?:\\.|[^"])*"\)|#cite\([^)]*\)|#[iI]mage\([^)]*\)'
      r'|@[A-Za-z0-9_.:+-]*[A-Za-z0-9_+-])',
    ).firstMatch(source.substring(i));
    if (atomMatch != null) {
      final raw = atomMatch.group(0)!;
      // A citation `@key` is only a reference at a break (start, whitespace,
      // `[`, `(`) — mirroring `_previewSource`. Without this guard the `@domain`
      // half of an email `foo@bar.com` is swallowed as a citation.
      final isCitation = raw.startsWith('@');
      if (!isCitation ||
          i == 0 ||
          _citationBreakBefore(source.codeUnitAt(i - 1))) {
        flush();
        parts.add(
          AnthorumInline.atom(
            source: raw,
            label: _atomLabel(raw),
            id: 'atom-${source.hashCode}-${atom++}',
          ),
        );
        i += raw.length;
        continue;
      }
    }
    if (source.codeUnitAt(i) == 35) {
      // Any other cleanly delimited call (e.g. #footnote[…], #link("url"))
      // becomes an inline protected atom so the surrounding prose stays
      // editable instead of collapsing the whole paragraph.
      final end = inlineCallEnd(source, i);
      if (end == null) return null;
      final raw = source.substring(i, end);
      flush();
      parts.add(
        AnthorumInline.atom(
          source: raw,
          label: _atomLabel(raw),
          id: 'atom-${source.hashCode}-${atom++}',
        ),
      );
      i = end;
      continue;
    }
    plain.writeCharCode(source.codeUnitAt(i));
    i++;
  }
  flush();
  return _normalize(parts);
}

/// Whether [source] is one of the app's own navigable reference calls
/// (link, tag, citation, mention, …) rather than a generic unknown wrapper
/// call. Reference atoms stay chips in Read mode; generic wrappers unwrap
/// to their inner text since there's nowhere to navigate to.
bool _isReferenceAtom(String source) =>
    source.startsWith('@') ||
    source.startsWith('#link(') ||
    startsWithHelperCall(source, 'ref-note') ||
    startsWithHelperCall(source, 'date-ref') ||
    startsWithHelperCall(source, 'attachment') ||
    startsWithHelperCall(source, 'tag') ||
    source.startsWith('#cite(') ||
    source.startsWith('#image(') ||
    source.startsWith('#Image(');

(int, String)? _imageLayout(String source) {
  final match = RegExp(
    r'#align\((left|center|right),\s*image\("(?:\\.|[^"])*",\s*width:\s*(33|60|100)%\)\)',
  ).firstMatch(source);
  return match == null ? null : (int.parse(match.group(2)!), match.group(1)!);
}

/// Asset path for a bare image or an image attachment; null for other atoms.
/// Thumbnail of a collapsed picture; the text after it moves up.
Widget _foldedStrip(Widget picture) => Align(
  alignment: Alignment.centerLeft,
  widthFactor: 1,
  heightFactor: 1,
  // Loose width: the image sizes itself to 64 px high at its own aspect (no transform, so
  // the toolbar's CompositedTransformTarget stays unscaled).
  child: SizedBox(
    key: const ValueKey('image-folded'),
    height: kImageFoldHeight,
    child: picture,
  ),
);

String? _imageAtomPath(String source) {
  final image = RegExp(r'^#[iI]mage\("((?:\\.|[^"])*)"').firstMatch(source);
  if (image != null) return unescapeTypstString(image.group(1)!);
  if (startsWithHelperCall(source, 'attachment') &&
      RegExp(r'kind:\s*"image"').hasMatch(source)) {
    final path = RegExp(r'"((?:\\.|[^"])*)"').firstMatch(source)?.group(1);
    if (path != null) return unescapeTypstString(path);
  }
  return null;
}

/// Asset path of an audio attachment atom; null for other atoms.
String? _audioAtomPath(String source) {
  if (!startsWithHelperCall(source, 'attachment') ||
      !RegExp(r'kind:\s*"audio"').hasMatch(source)) {
    return null;
  }
  final path = RegExp(r'"((?:\\.|[^"])*)"').firstMatch(source)?.group(1);
  return path == null
      ? null
      : unescapeTypstString(path).replaceFirst(RegExp(r'^/+'), '');
}

/// Inner content of a `#name(...)?[body]` call's trailing bracket group, or
/// the raw source unchanged if it has no bracket body.
///
/// The source of a quote follows its words after a dash, as Typst prints it.
String _atomBody(String source) {
  final start = callBodyStart(source);
  // Its first bracket belongs to the drawing's code, such as an axis label.
  if (start == null && source.startsWith('#figure(')) return _atomLabel(source);
  final open = start ?? source.indexOf('[');
  if (open < 0) return source;
  final close = _squareEnd(source, open);
  if (close == null) return source;
  final body = source.substring(open + 1, close - 1);
  if (!source.startsWith('#quote(')) return body;
  final by = RegExp(r'\battribution:\s*\[').firstMatch(source);
  if (by == null || by.end > open) return body;
  final byEnd = _squareEnd(source, by.end - 1);
  return byEnd == null
      ? body
      : '$body — ${source.substring(by.end, byEnd - 1)}';
}

/// A pasted URL usually arrives as its own label, so the chip ends up holding
/// the whole address — 827 of them in this vault, the longest 258 characters.
/// The chip is deliberately unbounded (a hand-authored `#step[...]` body must
/// stay readable), so a raw URL wrapped into a multi-line slab 70% of the
/// viewport wide, mid-sentence. Show what identifies the link instead: host,
/// plus a trimmed path when there is room.
String _shortenUrlLabel(String label) {
  if (label.length <= 48) return label;
  final uri = Uri.tryParse(label);
  if (uri == null || !uri.hasAuthority) return label;
  final host = uri.host.replaceFirst(RegExp(r'^www\.'), '');
  final path = uri.path.replaceFirst(RegExp(r'/$'), '');
  if (path.isEmpty || path == '/') return host;
  final tail = path.split('/').where((s) => s.isNotEmpty).last;
  return tail.length > 32 ? '$host/${tail.substring(0, 31)}…' : '$host/$tail';
}

/// The chip text of a passage: what was marked, not its id.
String passageChipLabel(int? page, String quote) {
  var text = quote.replaceAll(RegExp(r'\s+'), ' ');
  if (text.length > 120) text = '${text.substring(0, 119)}…';
  return '${page == null ? '' : 'p. $page: '}“$text”';
}

String _atomLabel(String source) {
  // Same bracket grammar the atom scanner uses: `\]` and one level of nesting.
  // With a plain `[^\]]*` a title like `… \[2026 Edition\]` matched nothing at
  // all, and the chip fell through to the quoted-string branch and displayed
  // the raw note id instead of the title.
  final content = RegExp(
    r'\[((?:\\.|[^\[\]]|\[(?:\\.|[^\[\]])*\])*)\]$',
  ).firstMatch(source)?.group(1);
  if (content != null && content.isNotEmpty) {
    if (!_isReferenceAtom(source)) {
      // Words of a callout or a footnote, without the marks around them.
      final parts = _parseInline(content);
      if (parts != null) {
        return [
          for (final part in parts) part.isAtom ? part.label! : part.text,
        ].join();
      }
    }
    final label = unescapeMarkup(content);
    // Only for links: a long label on any other atom is authored text.
    return source.startsWith('#link(') ? _shortenUrlLabel(label) : label;
  }
  if (startsWithHelperCall(source, 'passage')) {
    // The first quoted string is the passage id; show what was marked.
    final page = RegExp(r'\bpage:\s*(\d+)').firstMatch(source)?.group(1);
    final quote = RegExp(
      r'\bquote:\s*"((?:\\.|[^"\\])*)"',
    ).firstMatch(source)?.group(1);
    if (quote != null) {
      return passageChipLabel(
        page == null ? null : int.parse(page),
        unescapeTypstString(quote),
      );
    }
  }
  if (source.startsWith('#figure(')) {
    // Its first quoted string is part of the drawing's code.
    final caption = RegExp(
      r'\bcaption:\s*\[((?:\\.|[^\[\]])*)\]',
    ).firstMatch(source)?.group(1);
    return caption == null ? 'Figure' : 'Figure: ${unescapeMarkup(caption)}';
  }
  final quoted = RegExp(r'"((?:\\.|[^"])*)"').firstMatch(source)?.group(1);
  if (quoted != null) {
    return unescapeMarkup(quoted.replaceAll(r'\"', '"'));
  }
  if (source.startsWith('@')) return source.substring(1);
  if (source.startsWith('#cite(')) {
    return source.substring(6, source.length - 1);
  }
  if (source.startsWith('#image')) return 'Image';
  final name = RegExp(r'^#([A-Za-z][\w.\-]*)').firstMatch(source)?.group(1);
  if (name == null) return 'Reference';
  return switch (name) {
    'line' => 'Divider',
    'pagebreak' => 'Page break',
    'colbreak' => 'Column break',
    _ => '#$name',
  };
}

/// The chip icon for an inline atom, by what it points at: email vs web link,
/// tag, date, attachment, citation, and — via [resolvedKind] against the vault
/// index — the referenced note's kind (person/place/project/…).
IconData _atomIcon(String source, {String? resolvedKind}) {
  if (source.startsWith('#link(')) {
    final url =
        RegExp(r'^#link\("((?:\\.|[^"])*)"').firstMatch(source)?.group(1) ?? '';
    return url.startsWith('mailto:') ? Icons.alternate_email : AppIcons.link;
  }
  if (startsWithHelperCall(source, 'tag')) return Icons.tag;
  if (startsWithHelperCall(source, 'date-ref')) return AppIcons.calendarDate;
  if (startsWithHelperCall(source, 'attachment')) return Icons.attach_file;
  if (startsWithHelperCall(source, 'passage')) return Icons.format_quote;
  if (source.startsWith('#draft[')) return Icons.edit_note;
  if (source.startsWith('#figure(')) return Icons.insert_chart_outlined;
  if (source.startsWith('#cite(') || source.startsWith('@')) {
    return Icons.format_quote;
  }
  if (startsWithHelperCall(source, 'ref-note')) {
    return switch (resolvedKind) {
      'unresolved' => Icons.add_circle_outline,
      'ambiguous' => Icons.error_outline,
      _ => iconForKind(resolvedKind),
    };
  }
  return AppIcons.link;
}

String? _refNoteKind(String source, String? Function(String id)? resolveKind) {
  if (!startsWithHelperCall(source, 'ref-note')) return null;
  final id = RegExp(
    r'^#(?:tylog|anthorum)\.ref-note\("((?:\\.|[^"])*)"',
  ).firstMatch(source)?.group(1);
  return id == null ? null : resolveKind?.call(unescapeTypstString(id));
}

int? _squareEnd(String source, int open) {
  var depth = 0;
  for (var i = open; i < source.length; i++) {
    if (source.codeUnitAt(i) == 92) {
      i++;
      continue;
    }
    if (source.codeUnitAt(i) == 36) {
      final end = mathEnd(source, i);
      if (end != null) i = end - 1;
      continue;
    }
    if (source.codeUnitAt(i) == 91) depth++;
    if (source.codeUnitAt(i) == 93 && --depth == 0) return i + 1;
  }
  return null;
}

int _unescapedIndexOf(String source, String value, int start) {
  for (var i = start; i < source.length; i++) {
    if (_urlEnd(source, i) case final end?) {
      // `*https://example.org*`: the last mark is the end of the bold.
      i = end - 1;
      if (source[i] == value) return i;
      continue;
    }
    if (source[i] == value) {
      if (!_inWord(source, i)) return i;
      continue;
    }
    if (source.codeUnitAt(i) == 92) {
      i++;
    } else if (source.codeUnitAt(i) == 36) {
      final end = mathEnd(source, i);
      if (end != null) i = end - 1;
    }
  }
  return -1;
}

/// Exclusive end of a balanced, string-aware `(...)` group starting at
/// [open] (which must be `(`), or null if unbalanced.
int? _parenEnd(String source, int open) {
  var depth = 0;
  var inString = false;
  for (var i = open; i < source.length; i++) {
    final code = source.codeUnitAt(i);
    if (code == 92) {
      i++;
      continue;
    }
    if (code == 34) {
      inString = !inString;
      continue;
    }
    if (inString) continue;
    if (code == 40) depth++;
    if (code == 41 && --depth == 0) return i + 1;
  }
  return null;
}

/// Tries to parse `#highlight[...]` (default fill, stored as `''`) or
/// `#highlight(fill: <expr>)[...]` (verbatim fill expression) starting at
/// [i]. Returns the exclusive end index and the parsed nested parts, or
/// null if the shape doesn't match — in which case the caller falls through
/// to the generic inline-call handling, so a malformed/unsupported
/// `#highlight(...)` becomes a protected atom instead of destroying the
/// whole block.
(int, List<AnthorumInline>)? _tryParseHighlight(
  String source,
  int i,
  AnthorumInlineStyle inherited,
) {
  const name = '#highlight';
  if (!source.startsWith(name, i)) return null;
  final nameEnd = i + name.length;
  if (nameEnd >= source.length) return null;
  if (source.codeUnitAt(nameEnd) == 91) {
    final close = _squareEnd(source, nameEnd);
    if (close == null) return null;
    final nested = _parseInline(
      source.substring(nameEnd + 1, close - 1),
      inherited: inherited.copyWith(highlight: ''),
    );
    return nested == null ? null : (close, nested);
  }
  if (source.codeUnitAt(nameEnd) != 40) return null;
  final parenClose = _parenEnd(source, nameEnd);
  if (parenClose == null ||
      parenClose >= source.length ||
      source.codeUnitAt(parenClose) != 91) {
    return null;
  }
  final inner = source.substring(nameEnd + 1, parenClose - 1).trim();
  final fillMatch = RegExp(r'^fill:\s*(.*)$').firstMatch(inner);
  if (fillMatch == null) return null;
  final fill = fillMatch.group(1)!.trim();
  final squareClose = _squareEnd(source, parenClose);
  if (squareClose == null) return null;
  final nested = _parseInline(
    source.substring(parenClose + 1, squareClose - 1),
    inherited: inherited.copyWith(highlight: fill),
  );
  return nested == null ? null : (squareClose, nested);
}
