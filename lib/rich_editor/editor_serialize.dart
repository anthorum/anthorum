part of '../rich_editor.dart';

void _replaceInBlock(
  AnthorumBlock block,
  int start,
  int end,
  String replacement, {
  AnthorumInlineStyle? insertionStyle,
}) {
  // Convert only the parts the edit touches (plus the one before it, for the
  // inherited style): exploding a long paragraph into per-character units on
  // every keystroke cost ~25 ms on the A24 (P12).
  final parts = block.parts;
  int partAt(int offset) {
    var at = 0;
    for (var i = 0; i < parts.length; i++) {
      at += parts[i].isAtom ? 1 : parts[i].text.length;
      if (offset < at) return i;
    }
    return parts.length - 1;
  }

  final lo = parts.isEmpty ? 0 : partAt(math.max(0, start - 1));
  // Characters [start, end) are replaced; an insertion only needs part lo.
  final hi = parts.isEmpty ? -1 : (end > start ? partAt(end - 1) : lo);
  var base = 0;
  for (var i = 0; i < lo; i++) {
    base += parts[i].isAtom ? 1 : parts[i].text.length;
  }
  final part = hi == lo ? parts[lo] : null;
  if (part != null &&
      !part.isAtom &&
      (insertionStyle == null || insertionStyle == part.style)) {
    // Typing inside one text run (the common case): splice its string; one
    // run can be a whole long paragraph.
    block
      ..parts = _normalize([
        ...parts.sublist(0, lo),
        AnthorumInline.text(
          part.text.replaceRange(start - base, end - base, replacement),
          style: part.style,
        ),
        ...parts.sublist(lo + 1),
      ])
      ..dirty = true;
    return;
  }
  final units = _units(parts.sublist(lo, hi + 1));
  final from = start - base;
  final inherited =
      insertionStyle ??
      (from > 0 && from <= units.length
          ? units[from - 1].style.seen
          : from < units.length
          ? units[from].style.seen
          : const AnthorumInlineStyle());
  units.replaceRange(
    from,
    end - base,
    replacement.codeUnits.map((code) => _Unit(code, inherited, null)),
  );
  block
    ..parts = _normalize([
      // _normalize appends into the previous text part: copy the neighbours
      // it may merge into so the undo snapshot's parts stay untouched.
      for (var i = 0; i < lo; i++) i == lo - 1 ? parts[i].copy() : parts[i],
      ..._parts(units),
      for (var i = hi + 1; i < parts.length; i++)
        i == hi + 1 ? parts[i].copy() : parts[i],
    ])
    ..dirty = true;
}

void _styleBlock(
  AnthorumBlock block,
  int start,
  int end, {
  bool? bold,
  bool? italic,
  bool? strike,
  bool? underline,
  bool? mono,
  Object? highlight = _unsetHighlight,
  bool reset = false,
}) {
  final units = _units(block.parts);
  for (var i = start; i < end && i < units.length; i++) {
    if (units[i].atom != null) continue;
    final style = reset
        ? AnthorumInlineStyle(written: units[i].style.written)
        : units[i].style.copyWith(
            bold: bold,
            italic: italic,
            strike: strike,
            underline: underline,
            mono: mono,
            highlight: highlight,
          );
    units[i] = _Unit(units[i].code, style, null);
  }
  block
    ..parts = _parts(units)
    ..dirty = true;
}

List<_Unit> _units(Iterable<AnthorumInline> parts) => [
  for (final part in parts)
    if (part.isAtom)
      _Unit(0xFFFC, part.style, part)
    else
      for (final code in part.text.codeUnits) _Unit(code, part.style, null),
];

List<AnthorumInline> _parts(List<_Unit> units) {
  final result = <AnthorumInline>[];
  final codes = <int>[];
  AnthorumInlineStyle? style;
  void flush() {
    if (codes.isEmpty) {
      return;
    }
    result.add(AnthorumInline.text(String.fromCharCodes(codes), style: style!));
    codes.clear();
  }

  for (final unit in units) {
    if (unit.atom != null) {
      flush();
      result.add(unit.atom!.copy());
      style = null;
      continue;
    }
    if (style != null && style != unit.style) flush();
    style = unit.style;
    codes.add(unit.code);
  }
  flush();
  return _normalize(result);
}

List<AnthorumInline> _normalize(List<AnthorumInline> parts) {
  final result = <AnthorumInline>[];
  for (final part in parts) {
    if (!part.isAtom && part.text.isEmpty) continue;
    if (!part.isAtom &&
        result.isNotEmpty &&
        !result.last.isAtom &&
        result.last.style == part.style) {
      result.last.text += part.text;
    } else {
      result.add(part);
    }
  }
  return result;
}

AnthorumBlock _newParagraph(String text, int id, {required String separator}) =>
    AnthorumBlock(
      id: 'new-$id',
      style: AnthorumBlockStyle.paragraph,
      parts: [AnthorumInline.text(text)],
      originalSource: '',
      separator: separator,
      dirty: true,
    );

AnthorumBlock _blockFrom(
  AnthorumBlock original,
  List<_Unit> units, {
  AnthorumBlockStyle? style,
  int? headingLevel,
}) => AnthorumBlock(
  id: 'split-${DateTime.now().microsecondsSinceEpoch}-${units.hashCode}',
  style: style ?? original.style,
  parts: _parts(units),
  originalSource: '',
  separator: original.separator,
  dirty: true,
  headingLevel: headingLevel ?? original.headingLevel,
);

/// A paragraph line that begins with a Typst block marker (`= ` heading,
/// `- `/`+ ` list, `N. ` enum) is a *paragraph*
/// here, not that construct — but serialized verbatim it would re-parse as the
/// other kind, so `toSource` validation fails and the edit silently reverts
/// (the "can't press Enter / paste a list" bug). Escaping the first char keeps
/// the visible text identical (`_parseInline` unescapes any `\x`) while making
/// the line parse — and Typst-render — as literal prose.
/// A Typst list marker at the start of a line: indent, then `-`/`+`/`N.`,
/// then whitespace *or* end-of-line. Requiring the separator is what keeps
/// `-foo` (not a list item) and `1.5` out, while still matching a marker with
/// no content after it — the empty trailing bullet every Logseq page carries.
final _listMarker = RegExp(r'^([ \t]*)(?:([-+])|(\d+)\.)(?:[ \t]+|$)');

/// The inverse of [_listMarker]: a rendered glyph back to its source marker.
/// A line with no glyph is a continuation line and is returned untouched, so
/// glyph presence and marker presence stay one-to-one across the round trip.
String _serializeListLine(String line) {
  final glyph = RegExp(r'^([ \t]*)(?:(•)|(\d+)\.)[ \t]*').firstMatch(line);
  if (glyph == null) return line;
  return '${glyph.group(1)}${glyph.group(2) != null ? '- ' : '+ '}'
      '${line.substring(glyph.end)}';
}

/// Indented markers count too: block classification skips leading whitespace,
/// so `  - x` re-parses as a list just as `- x` does.
final _leadingBlockMarker = RegExp(r'^([ \t]*)(?:=+ |[-+] |\d+\. )');
String _escapeParagraphMarkers(String content) =>
    mapLinesOutsideMath(content, (line) {
      final marker = _leadingBlockMarker.firstMatch(line);
      // The escape goes *after* the indent — a leading `\ ` is a non-breaking
      // space in Typst, not an escaped marker.
      return marker == null
          ? line
          : '${marker[1]}\\${line.substring(marker[1]!.length)}';
    });

String _serializeBlock(AnthorumBlock block) {
  if (block.isProtected) return block.originalSource;
  final content = _serializeParts(block.parts);
  return switch (block.style) {
    AnthorumBlockStyle.heading => '${'=' * block.headingLevel} $content',
    // One mapper for both list styles: the *glyph* decides the marker, not the
    // block's style, so a `+` item inside a mostly-`-` block survives instead
    // of being rewritten as a bullet.
    AnthorumBlockStyle.bulletList || AnthorumBlockStyle.numberedList =>
      mapLinesOutsideMath(content, _serializeListLine),
    AnthorumBlockStyle.paragraph => _escapeParagraphMarkers(content),
    AnthorumBlockStyle.protected => block.originalSource,
    AnthorumBlockStyle.taskLine => replaceTaskText(
      block.originalSource,
      taskField(block.originalSource, 'id')!,
      block.visibleText.replaceFirst(
        RegExp(
          '^[$taskUncheckedGlyph$taskDoingGlyph$taskCheckedGlyph$taskCancelledGlyph] ',
        ),
        '',
      ),
    ),
  };
}

String _serializeParts(List<AnthorumInline> parts) {
  final out = StringBuffer();
  for (var i = 0; i < parts.length;) {
    if (parts[i].isAtom) {
      out.write(parts[i++].source!);
      continue;
    }
    // One run for the reader, also where a character has a writing of its own.
    final from = i;
    final style = parts[i].style.seen;
    while (i < parts.length &&
        !parts[i].isAtom &&
        parts[i].style.seen == style) {
      i++;
    }
    out.write(
      _serializeRun(parts.sublist(from, i), style, last: i == parts.length),
    );
  }
  return out.toString();
}

/// The text of one run as markup that reads back as the same characters.
/// [last] when nothing follows it in the block.
String _runMarkup(List<AnthorumInline> run, {required bool last}) {
  final text = run.map((part) => part.text).join();
  final written = List<String?>.filled(text.length, null);
  var at = 0;
  for (final part in run) {
    final own = part.style.written;
    final stands = own == null ? null : _keptWriting(own, 0)?.$1 ?? own;
    for (final rune in part.text.runes) {
      final character = String.fromCharCode(rune);
      if (character == stands) written[at] = own;
      at += character.length;
    }
  }
  final out = StringBuffer();
  for (var i = 0; i < text.length;) {
    final own = written[i];
    if (own == '<') {
      if (_labelPattern.matchAsPrefix(text, i) case final label?) {
        out.write(label[0]);
        i = label.end;
        continue;
      }
    } else if (own == r'\') {
      // Before another character it would escape that one.
      if (last && i + 1 == text.length) {
        out.write(own);
        break;
      }
    } else if (own == '/') {
      if (text.startsWith('//', i)) {
        out.write(own);
        i++;
        continue;
      }
    } else if (own != null) {
      out.write(own);
      i += _keptWriting(own, 0)!.$1.length;
      continue;
    }
    if (_urlEnd(text, i) case var end?) {
      // An escape in it ends the address for Typst.
      final escape = written.indexWhere((own) => own != null, i);
      if (escape >= 0 && escape < end) end = escape;
      if (_urlEnd(text.substring(i, end), 0) != null) {
        out.write(text.substring(i, end));
        i = end;
        continue;
      }
    }
    // Two slashes would start a comment.
    out.write(text.startsWith('//', i) ? r'\/' : _typedMarkup(text[i]));
    i++;
  }
  return out.toString();
}

/// Nesting order is innermost → outermost: raw backticks (mono) first —
/// Typst raw content can't contain other markup, so it must sit closest to
/// the text — then #emph/#strong/#strike/#underline, with #highlight
/// outermost since markup nests validly inside a highlighted region.
///
/// Known limitation: mono text containing a literal backtick cannot
/// round-trip (there is no escape for it in single-backtick raw); `toSource`
/// validation reverts the edit rather than emit broken Typst.
String _serializeRun(
  List<AnthorumInline> run,
  AnthorumInlineStyle style, {
  required bool last,
}) {
  final text = run.map((part) => part.text).join();
  final fence = '`' * style.fence;
  // Typst reads the first word after ``` as the language: code whose first
  // line is more than a bare tag (Backspace removed the line break) gets the
  // break back, so `Ты работаешь` stays code and is not a language `Ты`.
  final firstLine = text.split('\n').first;
  final lineBreak =
      style.fence >= 3 &&
          text.contains('\n') &&
          !RegExp(r'^[\p{L}\p{N}_-]*$', unicode: true).hasMatch(firstLine)
      ? '\n'
      : '';
  var value = style.mono
      ? '$fence$lineBreak$text$fence'
      : _runMarkup(run, last: last && style == const AnthorumInlineStyle());
  if (style.italic) value = '#emph[$value]';
  if (style.bold) value = '#strong[$value]';
  if (style.strike) value = '#strike[$value]';
  if (style.underline) value = '#underline[$value]';
  final highlight = style.highlight;
  if (highlight != null) {
    value = highlight.isEmpty
        ? '#highlight[$value]'
        : '#highlight(fill: $highlight)[$value]';
  }
  return value;
}

/// The round-trip validation failure — the one FormatException the commit path
/// treats as a benign normalization candidate for accept-and-resync (all other
/// guards, e.g. task integrity / protected crossing, must revert).
const _validateFailMessage = 'Rich editor could not validate Typst output.';

/// Normalizes away the newline differences a Typst round-trip is allowed to
/// introduce: a run of 3+ newlines collapses to the `\n\n` block separator, and
/// trailing newlines are dropped. Single (intra-paragraph) and double
/// (block-separator) newlines are preserved, so this treats block-structure
/// whitespace as benign while still catching any real content change.
String _canonicalNewlines(String s) =>
    s.replaceAll(RegExp(r'\n{3,}'), '\n\n').replaceFirst(RegExp(r'\n+$'), '');

bool _sameProtectedSources(AnthorumDocument a, AnthorumDocument b) {
  // In reading order: a formula left alone on its line moves from a part of
  // the paragraph to a block of its own, and is still the same formula.
  List<String?> sources(AnthorumDocument document) => [
    for (final block in document.blocks)
      if (block.isProtected)
        block.originalSource
      else
        for (final part in block.parts)
          if (part.isAtom) part.source,
  ];
  final aSources = sources(a);
  final bSources = sources(b);
  return aSources.length == bSources.length &&
      List.generate(
        aSources.length,
        (i) => aSources[i] == bSources[i],
      ).every((same) => same);
}

_Replacement _replacement(String oldText, String newText) {
  var start = 0;
  while (start < oldText.length &&
      start < newText.length &&
      oldText.codeUnitAt(start) == newText.codeUnitAt(start)) {
    start++;
  }
  var oldEnd = oldText.length;
  var newEnd = newText.length;
  while (oldEnd > start &&
      newEnd > start &&
      oldText.codeUnitAt(oldEnd - 1) == newText.codeUnitAt(newEnd - 1)) {
    oldEnd--;
    newEnd--;
  }
  return _Replacement(start, oldEnd, newText.substring(start, newEnd));
}
