part of '../rich_editor.dart';

const _object = '\uFFFC';

/// Icon and label shown for each [MagicAction] \u2014 the single source of truth
/// reused by both the Magic bottom-sheet menu (`app_mobile.dart`) and the
/// inline "/" command palette.
const Map<MagicAction, (IconData, String)> kMagicActionDisplay = {
  MagicAction.noteLink: (AppIcons.link, 'Note link'),
  MagicAction.mention: (Icons.alternate_email, 'Mention'),
  MagicAction.tag: (Icons.tag, 'Tag'),
  MagicAction.task: (Icons.task_alt, 'Task'),
  MagicAction.date: (AppIcons.calendarDate, 'Date'),
  MagicAction.time: (AppIcons.schedule, 'Time'),
  MagicAction.project: (Icons.work_outline, 'Part of…'),
  MagicAction.citation: (Icons.format_quote, 'Citation'),
  MagicAction.attachment: (Icons.attach_file, 'Attachment'),
  MagicAction.audio: (Icons.graphic_eq, 'Audio'),
  MagicAction.heading: (Icons.title, 'Heading'),
  MagicAction.bold: (Icons.format_bold, 'Bold'),
  MagicAction.italic: (Icons.format_italic, 'Italic'),
  MagicAction.strike: (Icons.format_strikethrough, 'Strikethrough'),
  MagicAction.underline: (Icons.format_underline, 'Underline'),
  MagicAction.mono: (Icons.code, 'Monospace'),
  MagicAction.highlight: (Icons.border_color, 'Highlight'),
  MagicAction.table: (Icons.table_chart, 'Table'),
  MagicAction.equation: (Icons.functions, 'Equation'),
  MagicAction.block: (Icons.dashboard_customize_outlined, 'Blocks'),
  MagicAction.report: (Icons.picture_as_pdf, 'Report'),
  MagicAction.articles: (Icons.article_outlined, 'Save links as articles'),
  MagicAction.draft: (Icons.edit_note, 'Draft note'),
};

const Map<String, List<MagicAction>> kMagicActionGroups = {
  'Insert': [
    MagicAction.noteLink,
    MagicAction.mention,
    MagicAction.tag,
    MagicAction.date,
    MagicAction.time,
    MagicAction.citation,
    MagicAction.attachment,
    MagicAction.audio,
    MagicAction.equation,
    MagicAction.block,
    MagicAction.draft,
  ],
  'Text style': [
    MagicAction.bold,
    MagicAction.italic,
    MagicAction.underline,
    MagicAction.strike,
    MagicAction.highlight,
    MagicAction.mono,
  ],
  'Structure': [
    MagicAction.task,
    MagicAction.project,
    MagicAction.heading,
    MagicAction.table,
    MagicAction.report,
    MagicAction.articles,
  ],
};

enum AnthorumBlockStyle {
  paragraph,
  heading,
  bulletList,
  numberedList,
  protected,
  taskLine,
}

/// Sentinel distinguishing "leave [AnthorumInlineStyle.highlight] unchanged"
/// from "set it to null" in [AnthorumInlineStyle.copyWith] and the plumbing
/// that forwards through [AnthorumDocument.toggle] / `_styleBlock`.
const Object _unsetHighlight = Object();

/// Verbatim Typst fill expressions for the four toolbar palette swatches.
/// `#highlight[...]` with no `fill:` argument (stored as `''`) renders with
/// Typst's own default fill, which is close to but not identical to
/// [kHighlightYellow] below.
const kHighlightYellow = 'rgb("#FFF59D")';
const kHighlightGreen = 'rgb("#C8E6C9")';
const kHighlightPink = 'rgb("#F8BBD0")';
const kHighlightBlue = 'rgb("#B3E5FC")';

const Map<String, Color> _highlightPalette = {
  '': Color(0xFFFFF59D),
  kHighlightYellow: Color(0xFFFFF59D),
  kHighlightGreen: Color(0xFFC8E6C9),
  kHighlightPink: Color(0xFFF8BBD0),
  kHighlightBlue: Color(0xFFB3E5FC),
};

/// Unknown/custom fill expressions (round-tripped verbatim but not in the
/// palette) fall back to this neutral tint rather than no highlight at all.
/// Shared by [_highlightColor] (painting) and [highlightSwatchColor] (menu
/// UI) so the two never disagree about what an unrecognized fill looks like.
Color _paletteColor(String fill) =>
    _highlightPalette[fill] ?? const Color(0x339E9E9E);

Color _highlightColor(String fill, Brightness brightness) {
  final color = _paletteColor(fill);
  return brightness == Brightness.dark
      ? Color.lerp(Colors.black.withValues(alpha: color.a), color, 0.4)!
      : color;
}

/// The highlight palette as offered to the user, in menu order: the verbatim
/// Typst `fill:` expression paired with its label. Single source of truth for
/// the toolbar's long-press menu and the Magic/slash colour picker, so the two
/// can never drift apart.
const List<(String, String)> kHighlightChoices = [
  ('', 'Default'),
  (kHighlightYellow, 'Yellow'),
  (kHighlightGreen, 'Green'),
  (kHighlightPink, 'Pink'),
  (kHighlightBlue, 'Blue'),
  (kHighlightNone, 'Remove highlight'),
];

/// The swatch colour for a [kHighlightChoices] fill, for menu UI. Public
/// counterpart to the private `_highlightColor` used during painting.
/// [kHighlightNone] ("remove") gets no fill at all rather than a tint.
Color highlightSwatchColor(String fill) =>
    fill == kHighlightNone ? Colors.transparent : _paletteColor(fill);

class AnthorumInlineStyle {
  const AnthorumInlineStyle({
    this.bold = false,
    this.italic = false,
    this.strike = false,
    this.underline = false,
    this.mono = false,
    this.fence = 1,
    this.highlight,
    this.written,
  });

  final bool bold;
  final bool italic;
  final bool strike;
  final bool underline;
  final bool mono;

  /// Backticks around a mono span: 3 for a ```lang … ``` code fence (W45.30).
  final int fence;

  /// `null` = no highlight; `''` = default-fill `#highlight[...]`; otherwise
  /// the verbatim Typst fill expression passed to `#highlight(fill: ...)`.
  final String? highlight;

  /// How the page writes this character when the editor would write it another
  /// way: `\~`, `\u{2014}`, a `\` before the line end, the `<` of a label. It
  /// says nothing about a character it does not stand for.
  final String? written;

  /// The style without [written]: what the reader sees.
  AnthorumInlineStyle get seen => written == null
      ? this
      : AnthorumInlineStyle(
          bold: bold,
          italic: italic,
          strike: strike,
          underline: underline,
          mono: mono,
          fence: fence,
          highlight: highlight,
        );

  AnthorumInlineStyle copyWith({
    bool? bold,
    bool? italic,
    bool? strike,
    bool? underline,
    bool? mono,
    int? fence,
    Object? highlight = _unsetHighlight,
    String? written,
  }) => AnthorumInlineStyle(
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    strike: strike ?? this.strike,
    underline: underline ?? this.underline,
    mono: mono ?? this.mono,
    fence: fence ?? this.fence,
    highlight: identical(highlight, _unsetHighlight)
        ? this.highlight
        : highlight as String?,
    written: written ?? this.written,
  );

  @override
  bool operator ==(Object other) =>
      other is AnthorumInlineStyle &&
      bold == other.bold &&
      italic == other.italic &&
      strike == other.strike &&
      underline == other.underline &&
      mono == other.mono &&
      fence == other.fence &&
      highlight == other.highlight &&
      written == other.written;

  @override
  int get hashCode => Object.hash(
    bold,
    italic,
    strike,
    underline,
    mono,
    fence,
    highlight,
    written,
  );
}

class AnthorumInline {
  AnthorumInline.text(this.text, {this.style = const AnthorumInlineStyle()})
    : source = null,
      label = null,
      id = null;

  AnthorumInline.atom({
    required this.source,
    required this.label,
    required this.id,
  }) : text = _object,
       style = const AnthorumInlineStyle();

  String text;
  AnthorumInlineStyle style;
  final String? source;
  final String? label;
  final String? id;

  bool get isAtom => source != null;

  AnthorumInline copy() => isAtom
      ? AnthorumInline.atom(source: source!, label: label!, id: id!)
      : AnthorumInline.text(text, style: style);
}

class AnthorumBlock {
  AnthorumBlock({
    required this.id,
    required this.style,
    required this.parts,
    required this.originalSource,
    required this.separator,
    this.dirty = false,
    this.protectedLabel,
    this.headingLevel = 1,
  });

  String id;
  AnthorumBlockStyle style;
  List<AnthorumInline> parts;
  final String originalSource;
  String separator;
  bool dirty;
  final String? protectedLabel;

  /// Number of leading `=` for a heading block (1-6); meaningless otherwise.
  int headingLevel;

  bool get isProtected => style == AnthorumBlockStyle.protected;
  String get visibleText =>
      isProtected ? _object : parts.map((part) => part.text).join();

  AnthorumBlock copy() => AnthorumBlock(
    id: id,
    style: style,
    parts: parts.map((part) => part.copy()).toList(),
    originalSource: originalSource,
    separator: separator,
    dirty: dirty,
    protectedLabel: protectedLabel,
    headingLevel: headingLevel,
  );
}

class AnthorumDocument {
  AnthorumDocument._({required this.prefix, required this.blocks});

  String prefix;
  List<AnthorumBlock> blocks;

  static AnthorumDocument parse(String source) {
    final managedImport = RegExp(
      r'^#import "/_system/(?:tylog|anthorum)\.typ" as (?:tylog|anthorum)(?:\r?\n(?:[ \t]*\r?\n)*|$)',
    ).matchAsPrefix(source);
    if (managedImport != null) {
      final document = _parseBody(source.substring(managedImport.end));
      document.prefix = '${managedImport.group(0)}${document.prefix}';
      return document;
    }
    return _parseBody(source);
  }

  static AnthorumDocument _parseBody(String source) {
    final parsed = parseControlledTypst(source);
    if (parsed.blocks.isEmpty) {
      return AnthorumDocument._(prefix: source, blocks: []);
    }

    var first = 0;
    var prefixEnd = parsed.blocks.first.start;
    final hasGeneratedHeader = RegExp(
      r'#show\s*:\s*(?:tylog|anthorum)\.note\.with\s*\(',
    ).hasMatch(source);
    if (hasGeneratedHeader &&
        parsed.blocks.first.kind == ControlledBlockKind.heading) {
      first = 1;
      prefixEnd = first < parsed.blocks.length
          ? parsed.blocks[first].start
          : source.length;
    }

    final blocks = <AnthorumBlock>[];
    for (var i = first; i < parsed.blocks.length; i++) {
      var block = parsed.blocks[i];
      if (block.kind == ControlledBlockKind.task) {
        final start = indexOfHelperCall(block.source, 'task');
        if (start >= 0 && inlineCallEnd(block.source, start) == null) {
          block = ControlledBlock(
            start: block.start,
            end: block.end,
            source: block.source,
            kind: ControlledBlockKind.raw,
            supported: false,
          );
        }
      }
      final nextStart = i + 1 < parsed.blocks.length
          ? parsed.blocks[i + 1].start
          : source.length;
      var separator = source.substring(block.end, nextStart);
      if (i == parsed.blocks.length - 1 &&
          separator.isNotEmpty &&
          separator.trim().isEmpty &&
          block.kind == ControlledBlockKind.paragraph) {
        block = ControlledBlock(
          start: block.start,
          end: nextStart,
          source: '${block.source}$separator',
          kind: block.kind,
          supported: block.supported,
        );
        separator = '';
      }
      blocks.add(_parseBlock(block, separator, i));
    }
    return AnthorumDocument._(
      prefix: source.substring(0, prefixEnd),
      blocks: blocks,
    ).._uniqueIds();
  }

  /// Gives a copy of a table, a chip or a formula an id of its own. An edit
  /// finds its target by id, so with one id for two it changes the first.
  void _uniqueIds() {
    final seen = <String>{};
    String own(String id) {
      var result = id;
      for (var n = 2; !seen.add(result); n++) {
        result = '$id~$n';
      }
      return result;
    }

    for (final block in blocks) {
      block.id = own(block.id);
      for (var i = 0; i < block.parts.length; i++) {
        final part = block.parts[i];
        if (!part.isAtom) continue;
        final id = own(part.id!);
        if (id == part.id) continue;
        block.parts[i] = AnthorumInline.atom(
          source: part.source,
          label: part.label,
          id: id,
        );
      }
    }
  }

  AnthorumDocument copy() => AnthorumDocument._(
    prefix: prefix,
    blocks: blocks.map((block) => block.copy()).toList(),
  );

  String get visibleText => [
    for (var i = 0; i < blocks.length; i++)
      '${blocks[i].visibleText}${gapAfter(i)}',
  ].join();

  /// What separates block [i] from the next one *on screen*.
  ///
  /// Mirrors [toSource]'s own fallback so the two never disagree. A run of
  /// consecutive `#tylog.task(...)` lines is separated by a single newline in
  /// the source — the shape every Logseq import produces — and hard-coding
  /// `'\n\n'` here put a blank line between every one of them. One imported
  /// daily note has a run of 97.
  String gapAfter(int index) {
    if (index >= blocks.length - 1) return '';
    final separator = blocks[index].separator;
    if (separator.isEmpty) return '\n\n';
    return RegExp(r'\n[ \t]*\n').hasMatch(separator) ? '\n\n' : '\n';
  }

  /// Visible-text offsets of each block, excluding the gap after it.
  List<({int start, int end})> get blockRanges => [
    for (final range in _ranges) (start: range.start, end: range.end),
  ];

  List<_BlockRange> get _ranges {
    final result = <_BlockRange>[];
    var cursor = 0;
    for (var i = 0; i < blocks.length; i++) {
      final end = cursor + blocks[i].visibleText.length;
      result.add(_BlockRange(i, cursor, end));
      cursor = end + gapAfter(i).length;
    }
    return result;
  }

  String sourceFor(String id) {
    for (final block in blocks) {
      if (block.id == id) return block.originalSource;
      for (final part in block.parts) {
        if (part.id == id) return part.source!;
      }
    }
    throw StateError('Protected Typst node no longer exists.');
  }

  /// What stands for each chip and special block, by its offset.
  Map<int, String> _labels() {
    final labels = <int, String>{};
    for (final range in _ranges) {
      final block = blocks[range.index];
      if (block.isProtected) {
        labels[range.start] = block.protectedLabel ?? 'Special block (code)';
        continue;
      }
      var cursor = range.start;
      for (final part in block.parts) {
        if (part.isAtom) labels[cursor] = part.label!;
        cursor += part.text.length;
      }
    }
    return labels;
  }

  String labelForOffset(int offset) {
    for (final range in _ranges) {
      final block = blocks[range.index];
      if (block.isProtected && offset == range.start) {
        return block.protectedLabel ?? 'Special block (code)';
      }
      if (offset < range.start || offset >= range.end) continue;
      var cursor = range.start;
      for (final part in block.parts) {
        if (part.isAtom && offset == cursor) return part.label!;
        cursor += part.text.length;
      }
    }
    return '';
  }

  String plainText(TextRange range) {
    final text = visibleText;
    final start = math.max(0, math.min(range.start, text.length));
    final end = math.max(start, math.min(range.end, text.length));
    final plain = text.substring(start, end);
    if (!plain.contains(_object)) return plain;
    final labels = _labels();
    return plain.replaceAllMapped(
      _object,
      (match) => labels[start + match.start] ?? '',
    );
  }

  void replace(
    int start,
    int end,
    String replacement, {
    AnthorumInlineStyle? insertionStyle,
  }) {
    if (start < 0 || end < start || end > visibleText.length) {
      throw RangeError.range(end, start, visibleText.length);
    }
    replacement = replacement.replaceAll(_object, '');
    if (blocks.isEmpty) {
      if (replacement.isEmpty) return;
      blocks = [_newParagraph(replacement, 0, separator: '')];
      return;
    }

    final startHit = _blockAt(start, preferPrevious: true);
    final endHit = _blockAt(end, preferPrevious: true);
    if (startHit != null &&
        endHit != null &&
        startHit.index == endHit.index &&
        !blocks[startHit.index].isProtected &&
        !replacement.contains('\n\n')) {
      final block = blocks[startHit.index];
      final localStart = (start - startHit.start).clamp(
        0,
        block.visibleText.length,
      );
      final localEnd = (end - startHit.start).clamp(
        0,
        block.visibleText.length,
      );
      if (block.style == AnthorumBlockStyle.taskLine) {
        if (replacement.contains('\n')) {
          throw const FormatException('Task text is a single line.');
        }
        if (localStart < 2 && localEnd > 0) {
          throw const FormatException(
            'The task checkbox is not editable text.',
          );
        }
      }
      _replaceInBlock(
        block,
        localStart,
        localEnd,
        replacement,
        insertionStyle: insertionStyle,
      );
      return;
    }

    _guardTaskLineIntegrity(start, end, replacement, startHit, endHit);
    _replaceAcrossBlocks(start, end, replacement, startHit, endHit);
  }

  /// A multi-block splice cannot preserve a taskLine's `#tylog.task(...)`
  /// call (recurrence, properties, id, ...) merely by retaining visible text. Refuse any multi-block/`\n\n`-containing edit that
  /// touches a task line unless it is a pure deletion that removes the
  /// whole task (the user deliberately deleted the line).
  ///
  /// The guard must inspect the same inclusive block-index span
  /// `_replaceAcrossBlocks` will rebuild — `_blockAt(..., preferPrevious:
  /// true)` resolves an offset sitting exactly on a task's trailing
  /// boundary TO the task, so a plain character-interval overlap check
  /// would miss a zero-width insertion at `range.end` that still dissolves
  /// the task.
  void _guardTaskLineIntegrity(
    int start,
    int end,
    String replacement,
    _BlockRange? startHit,
    _BlockRange? endHit,
  ) {
    final isPureDeletion = replacement.isEmpty;
    final first = startHit?.index ?? 0;
    final last = endHit?.index ?? blocks.length - 1;
    final ranges = _ranges;
    for (var i = first; i <= last && i < blocks.length; i++) {
      if (blocks[i].style != AnthorumBlockStyle.taskLine) continue;
      final range = ranges[i];
      final fullyCovered = range.start >= start && range.end <= end;
      if (!isPureDeletion || !fullyCovered) {
        throw const FormatException(
          'Edit would destroy a task; delete the whole task line instead.',
        );
      }
    }
  }

  void _replaceAcrossBlocks(
    int start,
    int end,
    String replacement,
    _BlockRange? startHit,
    _BlockRange? endHit,
  ) {
    final first = startHit?.index ?? 0;
    final last = endHit?.index ?? blocks.length - 1;
    final oldRanges = _ranges;
    final affectedStart = oldRanges[first].start;
    final affectedEnd = oldRanges[last].end;
    final units = <_Unit>[
      for (var i = first; i <= last; i++) ...[
        ..._units(blocks[i].parts),
        if (i < last) ..._units([AnthorumInline.text(gapAfter(i))]),
      ],
    ];
    units.replaceRange(
      start - affectedStart,
      end - affectedStart,
      _units([AnthorumInline.text(replacement)]),
    );
    final value = String.fromCharCodes(units.map((u) => u.code));
    final replacements = <AnthorumBlock>[];
    final segments = value.isEmpty ? const <String>[] : value.split('\n\n');
    var offset = 0;
    for (var i = 0; i < segments.length; i++) {
      final retained = i == 0 && start > affectedStart
          ? blocks[first]
          : i == segments.length - 1 && end < affectedEnd
          ? blocks[last]
          : null;
      final parts = units.sublist(offset, offset + segments[i].length);
      final block = retained == null
          ? (_newParagraph(
              '',
              DateTime.now().microsecondsSinceEpoch + i,
              separator: '',
            )..parts = _parts(parts))
          : _blockFrom(retained, parts);
      block.separator = i == segments.length - 1
          ? blocks[last].separator
          : '\n\n';
      replacements.add(block);
      offset += segments[i].length + 2;
    }
    final removedThroughEnd = replacements.isEmpty && last == blocks.length - 1;
    blocks.replaceRange(first, last + 1, replacements);
    if (removedThroughEnd && blocks.isNotEmpty) blocks.last.separator = '';
  }

  void toggle(
    TextRange selection, {
    bool? bold,
    bool? italic,
    bool? strike,
    bool? underline,
    bool? mono,
    Object? highlight = _unsetHighlight,
    bool reset = false,
  }) {
    if (!selection.isValid || selection.isCollapsed) return;
    for (final range in _ranges) {
      final start = math.max(selection.start, range.start);
      final end = math.min(selection.end, range.end);
      if (start >= end || blocks[range.index].isProtected) continue;
      _styleBlock(
        blocks[range.index],
        start - range.start,
        end - range.start,
        bold: bold,
        italic: italic,
        strike: strike,
        underline: underline,
        mono: mono,
        highlight: highlight,
        reset: reset,
      );
    }
  }

  int setBlockStyle(
    int offset,
    AnthorumBlockStyle style, {
    int headingLevel = 1,
    int listIndent = 0,
    String splitSeparator = '\n\n',
  }) {
    if (blocks.isEmpty) blocks = [_newParagraph('', 0, separator: '')];
    final hit = _blockAt(offset, preferPrevious: true);
    if (hit == null || blocks[hit.index].isProtected) return offset;
    final block = blocks[hit.index];
    final units = _units(block.parts);
    final local = (offset - hit.start).clamp(0, units.length);
    var lineStart = local;
    while (lineStart > 0 && units[lineStart - 1].code != 10) {
      lineStart--;
    }
    var lineEnd = local;
    while (lineEnd < units.length && units[lineEnd].code != 10) {
      lineEnd++;
    }
    final before = units.sublist(0, lineStart);
    final line = units.sublist(lineStart, lineEnd);
    final after = units.sublist(lineEnd);
    if (before.isNotEmpty && before.last.code == 10) before.removeLast();
    if (after.isNotEmpty && after.first.code == 10) after.removeAt(0);

    final togglingList =
        (style == AnthorumBlockStyle.bulletList ||
            style == AnthorumBlockStyle.numberedList) &&
        block.style == style;
    final togglingHeading =
        style == AnthorumBlockStyle.heading &&
        block.style == AnthorumBlockStyle.heading &&
        block.headingLevel == headingLevel;
    final targetStyle = togglingList || togglingHeading
        ? AnthorumBlockStyle.paragraph
        : style;
    var removedPrefix = 0;
    if (block.style == AnthorumBlockStyle.bulletList &&
        line.length >= 2 &&
        line[0].code == 0x2022 &&
        line[1].code == 32) {
      line.removeRange(0, 2);
      removedPrefix = 2;
    }
    if (block.style == AnthorumBlockStyle.numberedList) {
      final match = RegExp(
        r'^\d+\.\s',
      ).matchAsPrefix(String.fromCharCodes(line.map((unit) => unit.code)));
      if (match != null) {
        line.removeRange(0, match.end);
        removedPrefix = match.end;
      }
    }
    if (block.style == AnthorumBlockStyle.taskLine &&
        line.length >= 2 &&
        const {0x2610, 0x25D0, 0x2611, 0x2612}.contains(line[0].code) &&
        line[1].code == 32) {
      line.removeRange(0, 2);
      removedPrefix = 2;
    }
    var insertedPrefix = 0;
    if (targetStyle == AnthorumBlockStyle.bulletList) {
      final inherited = line.isEmpty
          ? const AnthorumInlineStyle()
          : line.first.style;
      line.insertAll(0, [
        for (var i = 0; i < listIndent; i++) _Unit(32, inherited, null),
      ]);
      line.insertAll(listIndent, [
        _Unit(0x2022, inherited, null),
        _Unit(32, inherited, null),
      ]);
      insertedPrefix = listIndent + 2;
    } else if (targetStyle == AnthorumBlockStyle.numberedList) {
      final inherited = line.isEmpty
          ? const AnthorumInlineStyle()
          : line.first.style;
      const prefix = '1. ';
      line.insertAll(0, [
        for (final code in prefix.codeUnits) _Unit(code, inherited, null),
      ]);
      insertedPrefix = prefix.length;
    }

    final replacements = <AnthorumBlock>[];
    if (before.isNotEmpty) replacements.add(_blockFrom(block, before));
    final target = _blockFrom(
      block,
      line,
      style: targetStyle,
      headingLevel: headingLevel,
    );
    replacements.add(target);
    if (after.isNotEmpty) replacements.add(_blockFrom(block, after));
    for (final replacement in replacements) {
      replacement.separator = splitSeparator;
    }
    replacements.last.separator = block.separator;
    blocks.replaceRange(hit.index, hit.index + 1, replacements);
    final targetIndex = hit.index + (before.isEmpty ? 0 : 1);
    final caretInLine = (local - lineStart - removedPrefix + insertedPrefix)
        .clamp(0, line.length);
    return _ranges[targetIndex].start + caretInLine;
  }

  /// Restyles every line a [start]..[end] selection touches — the multiline
  /// counterpart of [setBlockStyle] (which stays single-line for collapsed
  /// carets and is pinned by existing tests). One list block per source
  /// block: `\n\n` separators survive as block boundaries. Only list styles.
  int setBlockStyleRange(int start, int end, AnthorumBlockStyle style) {
    assert(
      style == AnthorumBlockStyle.bulletList ||
          style == AnthorumBlockStyle.numberedList,
    );
    if (blocks.isEmpty) blocks = [_newParagraph('', 0, separator: '')];
    final startHit = _blockAt(start, preferPrevious: true);
    final endHit = _blockAt(end, preferPrevious: true);
    if (startHit == null || endHit == null) return end;
    var caretIndex = -1;
    var addedBeforeCaret = 0;
    // Backward so replacements never shift the offsets of unprocessed blocks.
    for (var i = endHit.index; i >= startHit.index; i--) {
      final block = blocks[i];
      if (block.isProtected) continue;
      final range = _ranges[i];
      final units = _units(block.parts);
      var localStart = i == startHit.index
          ? (start - range.start).clamp(0, units.length)
          : 0;
      var localEnd = i == endHit.index
          ? (end - range.start).clamp(0, units.length)
          : units.length;
      // A selection ending at column 0 of a line touches none of its text —
      // step back so that line is left alone.
      if (localEnd > localStart &&
          localEnd > 0 &&
          units[localEnd - 1].code == 10) {
        localEnd--;
      }
      while (localStart > 0 && units[localStart - 1].code != 10) {
        localStart--;
      }
      while (localEnd < units.length && units[localEnd].code != 10) {
        localEnd++;
      }
      final before = units.sublist(0, localStart);
      final segment = units.sublist(localStart, localEnd);
      final after = units.sublist(localEnd);
      if (before.isNotEmpty && before.last.code == 10) before.removeLast();
      if (after.isNotEmpty && after.first.code == 10) after.removeAt(0);
      final targetStyle = block.style == style
          ? AnthorumBlockStyle.paragraph
          : style;
      final restyled = _restyleSegmentLines(
        segment,
        from: block.style,
        to: targetStyle,
      );
      final replacements = <AnthorumBlock>[];
      if (before.isNotEmpty) replacements.add(_blockFrom(block, before));
      replacements.add(_blockFrom(block, restyled, style: targetStyle));
      if (after.isNotEmpty) replacements.add(_blockFrom(block, after));
      for (final replacement in replacements) {
        replacement.separator = '\n\n';
      }
      replacements.last.separator = block.separator;
      blocks.replaceRange(i, i + 1, replacements);
      final targetIndex = i + (before.isEmpty ? 0 : 1);
      // Splits of a numbered block keep stale visible numbers, which would
      // fail toSource round-trip validation and silently revert the edit.
      _renumberBlock(targetIndex);
      if (before.isNotEmpty) _renumberBlock(i);
      if (after.isNotEmpty) _renumberBlock(targetIndex + 1);
      if (i == endHit.index) {
        caretIndex = targetIndex;
      } else {
        addedBeforeCaret += replacements.length - 1;
      }
    }
    if (caretIndex < 0) return end;
    return _ranges[caretIndex + addedBeforeCaret].end;
  }

  /// Strips [from]-style line prefixes and applies [to]-style prefixes on
  /// every line of [segment] (same per-line rules as [setBlockStyle]).
  List<_Unit> _restyleSegmentLines(
    List<_Unit> segment, {
    required AnthorumBlockStyle from,
    required AnthorumBlockStyle to,
  }) {
    final lines = <List<_Unit>>[[]];
    for (final unit in segment) {
      if (unit.code == 10) {
        lines.add(<_Unit>[]);
      } else {
        lines.last.add(unit);
      }
    }
    final result = <_Unit>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (from == AnthorumBlockStyle.bulletList &&
          line.length >= 2 &&
          line[0].code == 0x2022 &&
          line[1].code == 32) {
        line.removeRange(0, 2);
      } else if (from == AnthorumBlockStyle.numberedList) {
        final match = RegExp(
          r'^\d+\.\s',
        ).matchAsPrefix(String.fromCharCodes(line.map((unit) => unit.code)));
        if (match != null) line.removeRange(0, match.end);
      } else if (from == AnthorumBlockStyle.taskLine &&
          line.length >= 2 &&
          const {0x2610, 0x25D0, 0x2611, 0x2612}.contains(line[0].code) &&
          line[1].code == 32) {
        line.removeRange(0, 2);
      }
      final inherited = line.isEmpty
          ? const AnthorumInlineStyle()
          : line.first.style;
      if (to == AnthorumBlockStyle.bulletList) {
        line.insertAll(0, [
          _Unit(0x2022, inherited, null),
          _Unit(32, inherited, null),
        ]);
      } else if (to == AnthorumBlockStyle.numberedList) {
        line.insertAll(0, [
          for (final code in '${i + 1}. '.codeUnits)
            _Unit(code, inherited, null),
        ]);
      }
      if (i > 0) result.add(_Unit(10, inherited, null));
      result.addAll(line);
    }
    return result;
  }

  void replaceProtected(String id, String source) {
    final index = blocks.indexWhere((block) => block.id == id);
    if (index >= 0) {
      final parsed = parseControlledTypst(source);
      final single = parsed.blocks.length == 1
          ? _parseBlock(parsed.blocks.single, blocks[index].separator, index)
          : null;
      // Keep the block's id: open screens (table view) save to it again.
      final replacement = single != null
          ? AnthorumBlock(
              id: blocks[index].id,
              style: single.style,
              parts: single.parts,
              originalSource: single.originalSource,
              separator: single.separator,
              dirty: single.dirty,
              protectedLabel: single.protectedLabel,
              headingLevel: single.headingLevel,
            )
          : AnthorumBlock(
              id: blocks[index].id,
              style: AnthorumBlockStyle.protected,
              parts: const [],
              originalSource: source,
              separator: blocks[index].separator,
              dirty: false,
              protectedLabel: 'Special block (code)',
            );
      blocks[index] = replacement;
      _uniqueIds();
      return;
    }
    for (final block in blocks) {
      final part = block.parts.indexWhere((part) => part.id == id);
      if (part < 0) continue;
      block.parts[part] = AnthorumInline.atom(
        source: source,
        label: _atomLabel(source),
        id: id,
      );
      block.dirty = true;
      return;
    }
  }

  int insertSource(
    TextRange selection,
    String source, {
    required String label,
  }) {
    if (blocks.isEmpty) blocks = [_newParagraph('', 0, separator: '')];
    var insertion = selection;
    if (selection.start == selection.end) {
      final hit = _blockAt(selection.start, preferPrevious: true);
      if (hit != null) {
        final block = blocks[hit.index];
        if (block.style == AnthorumBlockStyle.bulletList ||
            block.style == AnthorumBlockStyle.numberedList) {
          final local = selection.start - hit.start;
          final lineStart = local == 0
              ? 0
              : block.visibleText.lastIndexOf('\n', local - 1) + 1;
          final marker = RegExp(
            r'[ \t]*(?:•|\d+\.)[ \t]*',
          ).matchAsPrefix(block.visibleText, lineStart);
          if (marker != null && local <= marker.end) {
            insertion = TextRange.collapsed(hit.start + marker.end);
          }
        }
      }
    }
    // A `#` call glued to a bare URL is swallowed by Typst's autolink and the
    // whole note stops compiling (2026-11-12 daily, W45.25).
    final pad =
        source.startsWith('#') &&
        RegExp(
          r'\S*://\S*$',
        ).hasMatch(visibleText.substring(0, insertion.start));
    _replaceWithParts(insertion, [
      if (pad) AnthorumInline.text(' '),
      AnthorumInline.atom(
        source: source,
        label: label,
        id: 'atom-${DateTime.now().microsecondsSinceEpoch}',
      ),
    ]);
    return insertion.start + (pad ? 2 : 1);
  }

  int insertImage(TextRange selection, String source) {
    final hit = _blockAt(selection.start, preferPrevious: true);
    if (hit != null &&
        blocks[hit.index].style != AnthorumBlockStyle.paragraph) {
      return insertSource(selection, source, label: _atomLabel(source));
    }
    replace(selection.start, selection.end, '');
    final currentHit = _blockAt(selection.start, preferPrevious: true);
    final image = _parseBlock(
      parseControlledTypst(source).blocks.single,
      '',
      blocks.length,
    );
    image.parts = image.parts
        .map(
          (part) => part.isAtom
              ? AnthorumInline.atom(
                  source: part.source,
                  label: part.label,
                  id: 'image-${DateTime.now().microsecondsSinceEpoch}',
                )
              : part,
        )
        .toList();
    if (currentHit == null) {
      blocks.add(image);
      return _ranges.last.end;
    }
    final current = blocks[currentHit.index];
    final units = _units(current.parts);
    final local = (selection.start - currentHit.start).clamp(0, units.length);
    final before = _parts(units.sublist(0, local));
    final after = _parts(units.sublist(local));
    final replacements = <AnthorumBlock>[
      if (before.isNotEmpty)
        _newParagraph('', 0, separator: '\n\n')..parts = before,
      image,
      if (after.isNotEmpty) _newParagraph('', 1, separator: '')..parts = after,
    ];
    for (final block in replacements.take(replacements.length - 1)) {
      block.separator = '\n\n';
    }
    replacements.last.separator = current.separator;
    blocks.replaceRange(currentHit.index, currentHit.index + 1, replacements);
    final index = currentHit.index + (before.isEmpty ? 0 : 1);
    return index + 1 < blocks.length
        ? _ranges[index + 1].start
        : _ranges[index].end;
  }

  void editImage(
    String id, {
    String? path,
    int? width,
    String? align,
    int move = 0,
    bool delete = false,
  }) {
    final index = blocks.indexWhere(
      (block) => block.parts.any((part) => part.id == id),
    );
    if (index < 0) return;
    final block = blocks[index];
    final part = block.parts.firstWhere((part) => part.id == id);
    final oldPath = _imageAtomPath(part.source!);
    if (oldPath == null) return;
    final alone =
        block.style == AnthorumBlockStyle.paragraph &&
        block.parts.where((part) => part.text.trim().isNotEmpty).length == 1;
    if (move != 0) {
      final next = index + move;
      if (!alone || next < 0 || next >= blocks.length) return;
      // The parser keeps a final paragraph's trailing newlines in its body.
      // Move those into the separator before swapping, so EOF whitespace stays at EOF.
      for (final position in [index, next]) {
        final current = blocks[position];
        if (current.style != AnthorumBlockStyle.paragraph) continue;
        final raw = current.dirty
            ? _serializeBlock(current)
            : current.originalSource;
        final tail = RegExp(r'\n[ \t\r\n]*$').firstMatch(raw);
        if (tail == null) continue;
        final units = _units(current.parts);
        units.removeRange(units.length - tail.group(0)!.length, units.length);
        blocks[position] = AnthorumBlock(
          id: current.id,
          style: current.style,
          parts: _parts(units),
          originalSource: raw.substring(0, tail.start),
          separator: '${tail.group(0)}${current.separator}',
        );
      }
      final moving = blocks[index];
      final separator = blocks[next].separator;
      blocks[next].separator = moving.separator;
      moving.separator = separator;
      blocks[index] = blocks[next];
      blocks[next] = moving;
      return;
    }
    if (delete && alone) {
      if (index == blocks.length - 1 && index > 0) {
        blocks[index - 1].separator = block.separator;
      }
      blocks.removeAt(index);
      return;
    }
    final layout = _imageLayout(part.source!);
    final replacement = delete
        ? ''
        : path != null
        ? part.source!.replaceAllMapped(
            RegExp(
              r'((?:#(?:tylog|anthorum)\.attachment|#?[iI]mage)\(\s*)"((?:\\.|[^"])*)"',
            ),
            (match) => '${match.group(1)}${typstString(path)}',
          )
        : imageAttachmentSource(
            oldPath,
            width: width ?? layout?.$1 ?? 60,
            align: align ?? layout?.$2 ?? 'center',
          );
    final raw = block.dirty ? _serializeBlock(block) : block.originalSource;
    var offset = 0;
    for (final atom in block.parts.where((part) => part.isAtom)) {
      final start = raw.indexOf(atom.source!, offset);
      if (start < 0) {
        throw const FormatException('Image span no longer exists.');
      }
      if (atom.id != id) {
        offset = start + atom.source!.length;
        continue;
      }
      final rewritten = raw.replaceRange(
        start,
        start + atom.source!.length,
        replacement,
      );
      final rebuilt = _parseBlock(
        parseControlledTypst(rewritten).blocks.single,
        block.separator,
        index,
      );
      // Keep atom identities stable while replacing only the selected source span.
      var oldIndex = 0;
      final oldAtoms = block.parts.where((part) => part.isAtom).toList();
      for (var i = 0; i < rebuilt.parts.length; i++) {
        final item = rebuilt.parts[i];
        if (!item.isAtom) continue;
        if (delete && oldAtoms[oldIndex].id == id) {
          oldIndex++;
        }
        rebuilt.parts[i] = AnthorumInline.atom(
          source: item.source,
          label: item.label,
          id: oldAtoms[oldIndex++].id,
        );
      }
      blocks[index] = rebuilt;
      return;
    }
  }

  /// [inPlace]: split a paragraph at the selection so the block lands there,
  /// not after the whole paragraph (To table on some of a paragraph's lines).
  int insertBlock(TextRange selection, String source, {bool inPlace = false}) {
    final offset = _insertBlock(selection, source, inPlace: inPlace);
    _uniqueIds();
    return offset;
  }

  int _insertBlock(
    TextRange selection,
    String source, {
    required bool inPlace,
  }) {
    final parsed = parseControlledTypst(source);
    final replacements = [
      for (var i = 0; i < parsed.blocks.length; i++)
        _parseBlock(parsed.blocks[i], '\n\n', blocks.length + i),
    ];
    // Multi-block sources are only allowed when every block is a task line
    // (the multiline convert-to-tasks flow); tables/equations stay one block.
    if (replacements.length != 1 &&
        !replacements.every(
          (block) => block.style == AnthorumBlockStyle.taskLine,
        )) {
      throw const FormatException('Magic block must contain one Typst block.');
    }
    final count = replacements.length;
    final isTask = replacements.last.style == AnthorumBlockStyle.taskLine;
    if (blocks.isEmpty) {
      blocks = [...replacements, _newParagraph('', count, separator: '')];
      return isTask ? _ranges[count - 1].end : 3;
    }
    replace(selection.start, selection.end, '');
    final hit = _blockAt(selection.start, preferPrevious: true);
    if (hit == null) {
      final firstIndex = blocks.length;
      blocks.addAll([
        ...replacements,
        _newParagraph('', blocks.length + count, separator: ''),
      ]);
      return isTask ? _ranges[firstIndex + count - 1].end : _ranges.last.start;
    }
    final current = blocks[hit.index];
    if (!current.isProtected && current.visibleText.isEmpty) {
      blocks.insertAll(hit.index, replacements);
      return isTask
          ? _ranges[hit.index + count - 1].end
          : _ranges[hit.index + count].start;
    }
    if (inPlace && !current.isProtected && count == 1) {
      final units = _units(current.parts);
      final local = (selection.start - hit.start).clamp(0, units.length);
      var a = local, b = local;
      while (a > 0 && units[a - 1].code == 10) {
        a--;
      }
      while (b < units.length && units[b].code == 10) {
        b++;
      }
      final before = _parts(units.sublist(0, a));
      final after = _parts(units.sublist(b));
      if (after.isNotEmpty) {
        final tail = current.separator;
        final rest = _newParagraph(
          '',
          DateTime.now().microsecondsSinceEpoch,
          separator: tail,
        )..parts = after;
        if (before.isEmpty) {
          blocks.replaceRange(hit.index, hit.index + 1, [
            ...replacements,
            rest,
          ]);
          return _ranges[hit.index + 1].start;
        }
        current
          ..parts = before
          ..separator = '\n\n'
          ..dirty = true;
        blocks.insertAll(hit.index + 1, [...replacements, rest]);
        return _ranges[hit.index + 2].start;
      }
    }
    final tailSeparator = current.separator;
    if (!current.isProtected) {
      final units = _units(current.parts);
      while (units.isNotEmpty && units.last.code == 10) {
        units.removeLast();
      }
      current.parts = _parts(units);
    }
    current
      ..separator = '\n\n'
      ..dirty = true;
    blocks.insertAll(hit.index + 1, replacements);
    final next = hit.index + 1 + count;
    if (next >= blocks.length ||
        blocks[next].isProtected ||
        blocks[next].visibleText.isNotEmpty) {
      blocks.insert(
        next,
        _newParagraph(
          '',
          DateTime.now().microsecondsSinceEpoch,
          separator: tailSeparator,
        ),
      );
    }
    return isTask ? _ranges[hit.index + count].end : _ranges[next].start;
  }

  int convertTaskLine(int offset, String id, {int prefixLength = 0}) {
    final hit = _blockAt(offset, preferPrevious: true);
    if (hit == null) return offset;
    final block = blocks[hit.index];
    if (!const {
      AnthorumBlockStyle.paragraph,
      AnthorumBlockStyle.bulletList,
      AnthorumBlockStyle.numberedList,
    }.contains(block.style)) {
      return offset;
    }
    final units = _units(block.parts);
    final local = (offset - hit.start).clamp(0, units.length);
    var start = local;
    var end = local;
    while (start > 0 && units[start - 1].code != 10) {
      start--;
    }
    while (end < units.length && units[end].code != 10) {
      end++;
    }
    final line = units.sublist(start + prefixLength, end);
    if (line.any((unit) => unit.atom != null)) {
      throw const FormatException(
        'Task text cannot contain inline Typst nodes.',
      );
    }
    final before = units.sublist(0, start);
    final after = units.sublist(end);
    if (before.isNotEmpty) before.removeLast();
    if (after.isNotEmpty) after.removeAt(0);
    final task = AnthorumDocument.parse(
      taskSnippet(
        id: id,
        text: String.fromCharCodes(line.map((unit) => unit.code)),
      ),
    ).blocks.single;
    final replacements = [
      if (before.isNotEmpty) _blockFrom(block, before),
      task,
      if (after.isNotEmpty) _blockFrom(block, after),
    ];
    for (final replacement in replacements) {
      replacement.separator = '\n\n';
    }
    replacements.last.separator = block.separator;
    blocks.replaceRange(hit.index, hit.index + 1, replacements);
    return _ranges[hit.index + (before.isEmpty ? 0 : 1)].start +
        2 +
        (local - start - prefixLength).clamp(0, line.length);
  }

  int insertNewline(int offset) {
    final hit = _blockAt(offset, preferPrevious: true);
    if (hit == null) return offset;
    if (blocks[hit.index].isProtected) {
      // At the chip's edges, Enter opens a writable paragraph next to the
      // protected node; anywhere on the chip itself it is still refused.
      if (offset == hit.end) {
        final protected = blocks[hit.index];
        blocks.insert(
          hit.index + 1,
          _newParagraph(
            '',
            DateTime.now().microsecondsSinceEpoch,
            separator: protected.separator,
          ),
        );
        protected.separator = '\n\n';
        return _ranges[hit.index + 1].start;
      }
      if (offset == hit.start) {
        // A chip cut out of a run of lines (`#table(` inside `#block[`) has a
        // single newline above it; the new paragraph needs a blank line there
        // too, or it re-parses into the block above (W45.34).
        if (hit.index > 0 && gapAfter(hit.index - 1) == '\n') {
          blocks[hit.index - 1].separator = '\n\n';
        }
        blocks.insert(
          hit.index,
          _newParagraph(
            '',
            DateTime.now().microsecondsSinceEpoch,
            separator: '\n\n',
          ),
        );
        // Caret stays with the chip; the blank line sits above it.
        return _ranges[hit.index + 1].start;
      }
      return offset;
    }
    final block = blocks[hit.index];
    if (block.style == AnthorumBlockStyle.taskLine) {
      final content = block.visibleText.length > 2
          ? block.visibleText.substring(2)
          : '';
      if (content.isEmpty) {
        return setBlockStyle(offset, AnthorumBlockStyle.paragraph);
      }
      // Same body as the protected trailing-edge branch above: a task line
      // never splits, Enter anywhere in it opens a fresh paragraph after it.
      blocks.insert(
        hit.index + 1,
        _newParagraph(
          '',
          DateTime.now().microsecondsSinceEpoch,
          separator: block.separator,
        ),
      );
      block.separator = '\n\n';
      return _ranges[hit.index + 1].start;
    }
    if (block.style == AnthorumBlockStyle.bulletList) {
      final units = _units(block.parts);
      final local = (offset - hit.start).clamp(0, units.length);
      var start = local;
      while (start > 0 && units[start - 1].code != 10) {
        start--;
      }
      var end = local;
      while (end < units.length && units[end].code != 10) {
        end++;
      }
      var prefixStart = start;
      while (prefixStart < end && units[prefixStart].code == 32) {
        prefixStart++;
      }
      final indent = prefixStart - start;
      final contentStart =
          prefixStart +
          (end - prefixStart >= 2 &&
                  units[prefixStart].code == 0x2022 &&
                  units[prefixStart + 1].code == 32
              ? 2
              : 0);
      if (units.sublist(contentStart, end).every((unit) => unit.code == 32)) {
        if (indent >= 2) {
          replace(hit.start + start, hit.start + start + 2, '');
          return offset - 2;
        }
        return setBlockStyle(offset, AnthorumBlockStyle.paragraph);
      }
      final insertion = '\n${' ' * indent}• ';
      replace(offset, offset, insertion);
      return offset + insertion.length;
    }
    if (block.style == AnthorumBlockStyle.numberedList) {
      final units = _units(block.parts);
      final local = (offset - hit.start).clamp(0, units.length);
      var start = local;
      while (start > 0 && units[start - 1].code != 10) {
        start--;
      }
      var end = local;
      while (end < units.length && units[end].code != 10) {
        end++;
      }
      final lineText = String.fromCharCodes(
        units.sublist(start, end).map((unit) => unit.code),
      );
      final indent = lineText.length - lineText.trimLeft().length;
      final itemText = lineText.substring(indent);
      final match = RegExp(r'^(\d+)\.\s').matchAsPrefix(itemText);
      final contentStart = start + indent + (match?.end ?? 0);
      if (units.sublist(contentStart, end).every((unit) => unit.code == 32)) {
        if (indent >= 2) {
          replace(hit.start + start, hit.start + start + 2, '');
          return offset - 2;
        }
        return setBlockStyle(offset, AnthorumBlockStyle.paragraph);
      }
      final nextNumber = (int.tryParse(match?.group(1) ?? '0') ?? 0) + 1;
      final insertion = '\n${' ' * indent}$nextNumber. ';
      replace(offset, offset, insertion);
      // Trailing items keep their old numbers after the splice (…2. \n2. b),
      // but Typst `+` enums auto-number 1..n, so the reparse renumbers and
      // `toSource` validation would reject the edit. Renumber to match.
      // ponytail: assumes single→double digit width stays stable for the caret
      // offset; a 9→10 rollover mid-list could shift the caret by one.
      _renumberBlock(_blockAt(offset, preferPrevious: true)?.index);
      return offset + insertion.length;
    }
    if (block.style != AnthorumBlockStyle.heading) {
      replace(offset, offset, '\n');
      return offset + 1;
    }
    final units = _units(block.parts);
    final local = (offset - hit.start).clamp(0, units.length);
    final heading = _blockFrom(block, units.sublist(0, local));
    final paragraph = _blockFrom(
      block,
      units.sublist(local),
      style: AnthorumBlockStyle.paragraph,
    );
    heading.separator = '\n\n';
    paragraph.separator = block.separator;
    blocks.replaceRange(hit.index, hit.index + 1, [heading, paragraph]);
    return _ranges[hit.index + 1].start;
  }

  /// Merges `blocks[index]` into the block before it — the inverse of
  /// [insertNewline], for Backspace at a block's start (deleting the inter-block
  /// separator, which no block owns as editable text). The merged content
  /// adopts the previous block's style so it round-trips: joined to a list it
  /// becomes a new item (glyph kept in the visible text to match the serialized
  /// `- `/`+ ` prefix), otherwise it joins with a plain line break. Returns the
  /// caret offset at the join (right before the merged-in content).
  int mergeBackward(int index) {
    final prev = blocks[index - 1];
    final cur = blocks[index];
    final joinOffset = _ranges[index - 1].end;
    bool isList(AnthorumBlock block) =>
        block.style == AnthorumBlockStyle.bulletList ||
        block.style == AnthorumBlockStyle.numberedList;
    var glyph = switch (prev.style) {
      AnthorumBlockStyle.bulletList => '\n• ',
      AnthorumBlockStyle.numberedList => '\n0. ',
      // A heading is a single line — join the text directly onto it
      // (`= Titlebody`) rather than with a `\n`, which would re-parse as a
      // separate paragraph and fail the round-trip.
      AnthorumBlockStyle.heading => '',
      _ => '\n',
    };
    var joined = [for (final part in cur.parts) part.copy()];
    // A list loses the marker of its first line only: that text joins the line
    // above, the other items stay a list.
    AnthorumBlock? rest;
    if (isList(cur)) {
      var units = _units(joined);
      units = units.sublist(_lineMarker(units, 0));
      if (isList(prev)) {
        glyph = '';
      } else {
        var next = 0;
        while (next < units.length &&
            !(units[next].code == 10 && _lineMarker(units, next + 1) > 0)) {
          next++;
        }
        if (next < units.length &&
            units.skip(next).any((unit) => unit.code != 10)) {
          rest = _blockFrom(cur, units.sublist(next + 1))
            ..separator = cur.separator;
          units = units.sublist(0, next);
        }
        // A heading is one line.
        if (prev.style == AnthorumBlockStyle.heading) {
          units = [
            for (final unit in units)
              unit.code == 10 ? _Unit(32, unit.style, null) : unit,
          ];
        }
      }
      joined = _parts(units);
    }
    final merged = [...prev.parts, AnthorumInline.text(glyph), ...joined];
    // Drop a trailing newline-only tail (the last block often carries the
    // file's trailing blank line) so a list block doesn't emit empty `- `
    // items when serialized.
    while (merged.isNotEmpty) {
      final last = merged.last;
      final trimmed = last.text.replaceFirst(RegExp(r'\n+$'), '');
      if (trimmed == last.text) break;
      if (trimmed.isEmpty) {
        merged.removeLast();
      } else {
        merged[merged.length - 1] = AnthorumInline.text(
          trimmed,
          style: last.style,
        );
        break;
      }
    }
    prev.parts = merged;
    prev.dirty = true;
    if (rest != null) {
      prev.separator = '\n\n';
      blocks[index] = rest;
      _renumberBlock(index);
    } else {
      if (index == blocks.length - 1) prev.separator = cur.separator;
      blocks.removeAt(index);
    }
    if (prev.style == AnthorumBlockStyle.numberedList) {
      _renumberBlock(index - 1);
    }
    return joinOffset + glyph.length;
  }

  /// The length of the bullet or number at [start] of [units], with its indent;
  /// 0 when that line has none.
  int _lineMarker(List<_Unit> units, int start) {
    if (start >= units.length) return 0;
    final end = math.min(units.length, start + 40);
    return RegExp(r'[ \t]*(?:• |\d+\. )')
            .matchAsPrefix(
              String.fromCharCodes([
                for (var i = start; i < end; i++) units[i].code,
              ]),
            )
            ?.end ??
        0;
  }

  /// Deletes the newline at [offset] inside a list together with the marker of
  /// the line that moves up. False when this is no such place.
  bool joinListLines(int offset) {
    final hit = _blockAt(offset, preferPrevious: true);
    if (hit == null) return false;
    final block = blocks[hit.index];
    if (block.style != AnthorumBlockStyle.bulletList &&
        block.style != AnthorumBlockStyle.numberedList) {
      return false;
    }
    final units = _units(block.parts);
    final local = offset - hit.start;
    if (local < 0 || local >= units.length || units[local].code != 10) {
      return false;
    }
    final marker = _lineMarker(units, local + 1);
    if (marker == 0) return false;
    replace(offset, offset + 1 + marker, '');
    _renumberBlock(hit.index);
    return true;
  }

  /// Rewrites a numbered-list block's visible numbers to a contiguous 1..n
  /// (what a Typst `+` enum renders and what the reparse produces) by round-
  /// tripping just that block through the serializer/parser.
  void _renumberBlock(int? index) {
    if (index == null || index < 0 || index >= blocks.length) return;
    final block = blocks[index];
    if (block.style != AnthorumBlockStyle.numberedList) return;
    final parsed = parseControlledTypst(_serializeBlock(block));
    if (parsed.blocks.length != 1) return;
    final rebuilt = _parseBlock(parsed.blocks.first, block.separator, index);
    if (rebuilt.style != AnthorumBlockStyle.numberedList) return;
    block
      ..parts = rebuilt.parts
      ..dirty = true;
    _uniqueIds();
  }

  void _replaceWithParts(TextRange selection, List<AnthorumInline> inserted) {
    final hit = _blockAt(selection.start, preferPrevious: true);
    if (hit == null || blocks[hit.index].isProtected) return;
    final block = blocks[hit.index];
    final localStart = (selection.start - hit.start).clamp(
      0,
      block.visibleText.length,
    );
    final localEnd = (selection.end - hit.start).clamp(
      0,
      block.visibleText.length,
    );
    final units = _units(block.parts);
    units.replaceRange(
      localStart,
      localEnd,
      inserted.expand((part) => _units([part])),
    );
    block
      ..parts = _parts(units)
      ..dirty = true;
    _uniqueIds();
  }

  List<AnthorumInline>? _inlineFragment(TextRange selection) {
    if (!selection.isValid || selection.isCollapsed) return null;
    final start = _blockAt(selection.start, preferPrevious: true);
    final end = _blockAt(selection.end, preferPrevious: true);
    if (start == null ||
        end == null ||
        start.index != end.index ||
        blocks[start.index].isProtected) {
      return null;
    }
    final block = blocks[start.index];
    final units = _units(block.parts);
    final localStart = (selection.start - start.start).clamp(0, units.length);
    final localEnd = (selection.end - start.start).clamp(0, units.length);
    return _parts(units.sublist(localStart, localEnd));
  }

  String toSource({bool validate = true}) {
    final buffer = StringBuffer(prefix);
    for (var i = 0; i < blocks.length; i++) {
      final block = blocks[i];
      buffer.write(block.dirty ? _serializeBlock(block) : block.originalSource);
      if (block.separator.isNotEmpty) {
        buffer.write(block.separator);
      } else if (i + 1 < blocks.length) {
        buffer.write('\n\n');
      }
    }
    var source = buffer.toString();
    final lastContent = blocks.isEmpty
        ? null
        : blocks.lastWhere(
            (block) => block.visibleText.trim().isNotEmpty,
            orElse: () => blocks.last,
          );
    // Empty task continuations stay editable, but their gaps must not accumulate at EOF.
    if (lastContent?.style == AnthorumBlockStyle.taskLine &&
        source.endsWith('\n')) {
      source = '${source.trimRight()}\n';
    }
    if (validate) {
      final reparsed = AnthorumDocument.parse(source);
      // Accept-and-tolerate: a reparse that differs from the live model ONLY in
      // block-structure newlines — a trailing blank line, or a 3+ newline run
      // Typst collapses back to one paragraph break — is a benign
      // normalization, not corruption. The model keeps the user's transient
      // state (e.g. the blank line they just opened with Enter, which re-
      // persists on the next keystroke); the emitted source is its canonical
      // form. Reject only a real content change or a lost protected node.
      if (!_sameProtectedSources(reparsed, this) ||
          _canonicalNewlines(reparsed.visibleText) !=
              _canonicalNewlines(visibleText)) {
        throw const FormatException(_validateFailMessage);
      }
    }
    return source;
  }

  /// Spaces typed after a list glyph (`•   b`) are indentation, but Typst trims
  /// whitespace after a marker, so that text cannot be serialized and the edit
  /// silently reverts. Indentation lives in front of the glyph: returns the
  /// line start and allowed whitespace to insert, or null when inapplicable.
  ({int start, String replacement})? indentLineStart(
    int start,
    int end,
    String replacement,
  ) {
    if (start != end || replacement.isEmpty || replacement.trim().isNotEmpty) {
      return null;
    }
    final hit = _blockAt(start, preferPrevious: true);
    if (hit == null) return null;
    final block = blocks[hit.index];
    if (block.isProtected ||
        (block.style != AnthorumBlockStyle.bulletList &&
            block.style != AnthorumBlockStyle.numberedList)) {
      return null;
    }
    final text = block.visibleText;
    final local = start - hit.start;
    final lineStart = local == 0 ? 0 : text.lastIndexOf('\n', local - 1) + 1;
    // No `^`: matchAsPrefix anchors at lineStart, and `^` would pin to 0.
    final marker = RegExp(
      r'([ \t]*)(•|\d+\.)[ \t]*',
    ).matchAsPrefix(text, lineStart);
    if (marker == null ||
        local < lineStart + marker[1]!.length + marker[2]!.length ||
        local > marker.end) {
      return null;
    }
    final available =
        (_previousLineIndent(text, lineStart) + 2 - marker[1]!.length).clamp(
          0,
          replacement.length,
        );
    return (
      start: hit.start + lineStart,
      replacement: replacement.substring(0, available),
    );
  }

  /// Leading-whitespace width of the line before the one at [lineStart]; a
  /// list line may sit at most one level (2 spaces) deeper than that.
  static int _previousLineIndent(String text, int lineStart) {
    if (lineStart <= 0) return 0;
    final end = lineStart - 1; // the '\n' that ends the previous line
    final start = end == 0 ? 0 : text.lastIndexOf('\n', end - 1) + 1;
    final line = text.substring(start, end);
    return line.length - line.trimLeft().length;
  }

  _BlockRange? _blockAt(int offset, {required bool preferPrevious}) {
    final all = _ranges;
    for (final range in all) {
      if (offset >= range.start && offset < range.end) return range;
      if (offset == range.end && preferPrevious) return range;
      if (offset < range.start) return range;
    }
    return all.isEmpty ? null : all.last;
  }
}

class _AutocompleteState {
  const _AutocompleteState({
    required this.trigger,
    required this.mentionItems,
    required this.commandItems,
    required this.highlighted,
    required this.loading,
    this.taskItems = const [],
  });

  final List<String> taskItems;
  final AutocompleteTrigger trigger;
  final List<MentionSuggestion> mentionItems;
  final List<MagicAction> commandItems;
  final int highlighted;
  final bool loading;

  _AutocompleteState copyWith({int? highlighted}) => _AutocompleteState(
    trigger: trigger,
    mentionItems: mentionItems,
    commandItems: commandItems,
    highlighted: highlighted ?? this.highlighted,
    loading: loading,
    taskItems: taskItems,
  );
}

class _Unit {
  const _Unit(this.code, this.style, this.atom);
  final int code;
  final AnthorumInlineStyle style;
  final AnthorumInline? atom;
}

class _BlockRange {
  const _BlockRange(this.index, this.start, this.end);
  final int index;
  final int start;
  final int end;
}

class _Replacement {
  const _Replacement(this.start, this.oldEnd, this.replacement);
  final int start;
  final int oldEnd;
  final String replacement;
}

class _Snapshot {
  const _Snapshot(this.document, this.value, this.taken);
  final AnthorumDocument document;
  final TextEditingValue value;

  /// How many changes of other devices this state already holds.
  final int taken;
}

class _RichClipboard {
  const _RichClipboard(this.plain, this.parts);
  final String plain;
  final List<AnthorumInline>? parts;
}

bool magicActionMatches(MagicAction action, String query) {
  final terms = [
    kMagicActionDisplay[action]?.$2 ?? action.name,
    ...switch (action) {
      MagicAction.time => ['now', 'current time'],
      MagicAction.attachment => ['image', 'photo', 'picture'],
      _ => <String>[],
    },
  ];
  return terms.any((term) => term.toLowerCase().contains(query.toLowerCase()));
}

/// Whether [a] and [b] hold the same characters with the same inline style and
/// source, ignoring newlines. One linear pass with no per-character allocation:
/// it runs on every save/sync round-trip of the open note, where building two
/// per-character lists stalled the UI on long notes.
bool sameStyledText(AnthorumDocument a, AnthorumDocument b) {
  final pa = [for (final block in a.blocks) ...block.parts];
  final pb = [for (final block in b.blocks) ...block.parts];
  var ia = 0, ja = 0, ib = 0, jb = 0;
  while (true) {
    while (ia < pa.length) {
      final text = pa[ia].text;
      if (ja >= text.length) {
        ia++;
        ja = 0;
      } else if (text.codeUnitAt(ja) == 0x0A) {
        ja++;
      } else {
        break;
      }
    }
    while (ib < pb.length) {
      final text = pb[ib].text;
      if (jb >= text.length) {
        ib++;
        jb = 0;
      } else if (text.codeUnitAt(jb) == 0x0A) {
        jb++;
      } else {
        break;
      }
    }
    if (ia == pa.length || ib == pb.length) {
      return ia == pa.length && ib == pb.length;
    }
    final x = pa[ia], y = pb[ib];
    if (x.text.codeUnitAt(ja) != y.text.codeUnitAt(jb) ||
        x.style != y.style ||
        x.source != y.source) {
      return false;
    }
    ja++;
    jb++;
  }
}
