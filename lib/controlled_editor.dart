import 'dart:math' show max;

import 'package:flutter/services.dart';
import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/values.dart';

import 'rich_editor/math_syntax.dart';
import 'typst_brackets.dart';

enum ControlledBlockKind {
  heading,
  paragraph,
  list,
  task,
  table,
  equation,
  raw,
}

class ControlledBlock {
  const ControlledBlock({
    required this.start,
    required this.end,
    required this.source,
    required this.kind,
    required this.supported,
  });

  final int start;
  final int end;
  final String source;
  final ControlledBlockKind kind;
  final bool supported;
}

class ControlledDocument {
  const ControlledDocument({required this.source, required this.blocks});

  final String source;
  final List<ControlledBlock> blocks;
}

ControlledDocument parseControlledTypst(String source) {
  final bodyStart = _bodyStart(source);
  final blocks = <ControlledBlock>[];
  var start = bodyStart;
  var scan = bodyStart;
  var semanticEnd = bodyStart;
  for (final separator in RegExp(r'\n[ \t]*\n').allMatches(source, bodyStart)) {
    while (scan <= separator.start) {
      final end = _semanticBlockEnd(source, scan, source.length);
      if (end != null && end > semanticEnd) semanticEnd = end;
      if (semanticEnd > separator.start) {
        scan = semanticEnd;
        break;
      }
      // Skip a semantic block's own lines: a fence's closing ``` is not an
      // opener.
      final newline = end != null && end > scan
          ? source.indexOf('\n', end)
          : lineBreakAfterMath(source, scan, source.length);
      if (newline < 0) break;
      scan = newline + 1;
    }
    if (separator.start < semanticEnd) continue;
    _addBlocks(source, start, separator.start, blocks);
    start = separator.end;
    scan = start;
  }
  _addBlocks(source, start, source.length, blocks);
  return ControlledDocument(source: source, blocks: blocks);
}

void _addBlocks(
  String source,
  int start,
  int end,
  List<ControlledBlock> blocks,
) {
  var cursor = start;
  while (cursor < end) {
    while (cursor < end && _isNewline(source.codeUnitAt(cursor))) {
      cursor++;
    }
    if (cursor >= end) break;

    final semanticEnd = _semanticBlockEnd(source, cursor, end);
    if (semanticEnd != null) {
      blocks.add(_block(source, cursor, semanticEnd));
      cursor = semanticEnd;
      continue;
    }

    var blockEnd = end;
    var nextLine = lineBreakAfterMath(source, cursor, end);
    while (nextLine >= 0 && nextLine + 1 < end) {
      nextLine++;
      if (_semanticBlockEnd(source, nextLine, end) != null) {
        blockEnd = nextLine - 1;
        break;
      }
      nextLine = lineBreakAfterMath(source, nextLine, end);
    }
    if (blockEnd > cursor) blocks.add(_block(source, cursor, blockEnd));
    cursor = blockEnd;
  }
}

int? _semanticBlockEnd(String source, int start, int limit) {
  var contentStart = start;
  while (contentStart < limit) {
    final code = source.codeUnitAt(contentStart);
    if (code != 32 && code != 9) break;
    contentStart++;
  }
  final lineEnd = source.indexOf('\n', contentStart);
  final boundedLineEnd = lineEnd < 0 || lineEnd > limit ? limit : lineEnd;
  final line = source.substring(contentStart, boundedLineEnd);

  // A ``` fence is one block up to its closing ```: inside it `= x` is no
  // heading and a blank line no break (W45.29, and an article whose fence
  // opened with a `====` banner line).
  if (_opensFence(line)) {
    final close = source.indexOf('```', boundedLineEnd);
    if (close >= 0) {
      final closeLineEnd = source.indexOf('\n', close + 3);
      final end = closeLineEnd < 0 ? source.length : closeLineEnd;
      if (end <= limit) return end;
    }
  }
  if (RegExp(r'^=+\s').hasMatch(line)) return boundedLineEnd;
  final mathBlock = mathBlockEnd(source, contentStart, limit: limit);
  if (mathBlock != null) return mathBlock;
  // Skipped *after* the heading/equation checks above on purpose: `- = foo` is
  // a list item, not a heading, and classifying it as one crashes _parseBlock
  // on a null `^=+` match.
  final callStart = contentStart + (_listItemMarker.firstMatch(line)?.end ?? 0);
  for (final prefix in const ['#tylog.task(', '#anthorum.task(', '#table(']) {
    if (!source.startsWith(prefix, callStart)) continue;
    final open = source.indexOf('(', callStart);
    final close = parenEnd(source, open);
    if (close != null && close <= limit) return close;
  }
  return null;
}

/// A line that opens a ``` fence: an odd number of ```, as in Typst, which
/// opens raw text at any unpaired ``` (text before it or code right after it,
/// `x```py` or ```` ```code ````, is what typing or Backspace at a code
/// block's edge leaves). The caller still needs a closing ``` later.
bool _opensFence(String line) => '```'.allMatches(line).length.isOdd;

/// A ```…``` span; its lines are code, not list items.
final _fenceSpan = RegExp(r'```[\s\S]*?```');

/// A leading list/enum marker. A `#tylog.task(...)` written as a list item
/// (`- #tylog.task(...)` — the shape the Logseq importer emits) is still its
/// own semantic block; the marker stays inside the block source and is
/// re-emitted verbatim, so it round-trips byte-for-byte.
final _listItemMarker = RegExp('^$_marker[ \\t]+');

const _marker = r'(?:[-+]|\d+\.)';

/// A line of a list, with its indent.
final _listLine = RegExp('^([ \\t]*)$_marker ', multiLine: true);

/// Whether [value] starts a `prefix` call, with or without a list marker in
/// front of it. Shared by [_semanticBlockEnd] and [_block] so the two can never
/// disagree about where a block starts.
bool _startsCall(String value, String prefix) =>
    value.startsWith(prefix) ||
    value.replaceFirst(_listItemMarker, '').startsWith(prefix);

bool _isNewline(int code) => code == 10 || code == 13;

String controlledBlockPreview(ControlledBlock block) {
  final source = block.source.trim();
  return switch (block.kind) {
    ControlledBlockKind.heading => source.replaceFirst(RegExp(r'^=+\s*'), ''),
    ControlledBlockKind.list =>
      source
          .split('\n')
          .map(
            (line) => _inlinePreview(
              // Indent survives the swap: it is what makes the list nest.
              line.replaceFirstMapped(_listLine, (marker) => '${marker[1]}• '),
            ),
          )
          .join('\n'),
    ControlledBlockKind.task => _namedString(source, 'text') ?? 'Task',
    ControlledBlockKind.table => 'Table',
    ControlledBlockKind.equation => mathText(source),
    ControlledBlockKind.raw => 'Special block (code)',
    ControlledBlockKind.paragraph => _inlinePreview(source),
  };
}

/// Each block of [source] that mentions one of [targets], with the section
/// ([heading]) or passage ([label]) its first link there points at; both
/// null for the whole page.
List<({String text, String? heading, String? label})> mentionParts(
  String source,
  Set<String> targets,
) {
  if (targets.isEmpty) return const [];
  final result = <({String text, String? heading, String? label})>[];
  for (final block in parseControlledTypst(source).blocks) {
    if (!_blockMentions(block.source, targets)) continue;
    final text = controlledBlockPreview(block).trim();
    if (text.isEmpty) continue;
    final args = _refNoteCall
        .allMatches(block.source)
        .where((m) => targets.contains(m.group(1)!.trim().toLowerCase()))
        .firstOrNull
        ?.group(2);
    String? field(String name) =>
        args == null ? null : _namedString(args, r'\b' + name);
    result.add((text: text, heading: field('heading'), label: field('label')));
  }
  return result;
}

final _refNoteTarget = RegExp(
  r'#(?:tylog|anthorum)\.ref-note\("((?:\\.|[^"])*)"',
);
final _refNoteCall = RegExp(
  r'#(?:tylog|anthorum)\.ref-note\("((?:\\.|[^"])*)"((?:\s*,\s*[\w-]+\s*:\s*"(?:\\.|[^"])*")*)',
);
final _atMention = RegExp(r'(?:^|[\s\[(])@([A-Za-z0-9_.:+-]*[A-Za-z0-9_+-])');
final _wikiTarget = RegExp(r'\[\[([^\]]+)\]\]');

bool _blockMentions(String blockSource, Set<String> targets) {
  bool hit(Iterable<RegExpMatch> matches) =>
      matches.any((m) => targets.contains(m.group(1)!.trim().toLowerCase()));
  return hit(_refNoteTarget.allMatches(blockSource)) ||
      hit(_atMention.allMatches(blockSource)) ||
      hit(_wikiTarget.allMatches(blockSource)) ||
      _citeCall
          .allMatches(blockSource)
          .any((call) => hit(_citeLabel.allMatches(call.group(1)!)));
}

final _citeCall = RegExp(r'#cite\(([^)]*)\)');
final _citeLabel = RegExp(r'<([^<>\s]+)>');

ControlledBlock _block(String source, int start, int end) {
  final raw = source.substring(start, end);
  final trimmed = raw.trimLeft();
  final kind = switch (trimmed) {
    String value
        when _startsCall(value, '#tylog.task(') ||
            _startsCall(value, '#anthorum.task(') =>
      ControlledBlockKind.task,
    String value when _startsCall(value, '#table(') =>
      ControlledBlockKind.table,
    String value when mathBlockEnd(value, 0) == value.length =>
      ControlledBlockKind.equation,
    String value when RegExp(r'^=+\s').hasMatch(value) =>
      ControlledBlockKind.heading,
    // A fence's lines are code: `- x` inside it is not a list item.
    String value
        when _listLine.hasMatch(
          withoutMath(value.replaceAll(_fenceSpan, '')),
        ) =>
      ControlledBlockKind.list,
    _ => ControlledBlockKind.paragraph,
  };
  final supported =
      kind != ControlledBlockKind.paragraph || _inlineCodeDelimited(raw);
  return ControlledBlock(
    start: start,
    end: end,
    source: raw,
    kind: supported ? kind : ControlledBlockKind.raw,
    supported: supported,
  );
}

/// A paragraph stays editable when every `#` in it starts a cleanly
/// delimited inline call; each such call becomes a protected inline atom.
bool _inlineCodeDelimited(String raw) {
  for (var i = 0; i < raw.length; i++) {
    final code = raw.codeUnitAt(i);
    if (code == 92) {
      i++;
      continue;
    }
    // A backtick span is raw: `_parseInline` does no markup parsing inside it,
    // so a `#` in there never becomes a call and must not be judged as one.
    // Without this a password like `uW!w9AfvTQU3SS#77` made inlineCallEnd
    // return null and collapsed the whole note into one special block.
    // Same condition as the parser: only a *closed* span is raw.
    //
    // ponytail: this unlocks 596 previously-uneditable blocks across the real
    // vault (1083 -> 487 protected), at the cost of 11 more Enter-at-block-end
    // reverts per 14851 probed edits — those blocks are mostly code, and
    // paragraph-boundary Enter was already the one weak spot. Fix that
    // boundary case if the rate ever matters; it fails safe (edit reverts with
    // an error, nothing is corrupted).
    if (code == 96) {
      final close = raw.indexOf('`', i + 1);
      if (close > i) {
        i = close;
        continue;
      }
    }
    if (code == 36) {
      final end = mathEnd(raw, i);
      if (end != null) i = end - 1;
      continue;
    }
    if (code != 35) continue;
    final end = inlineCallEnd(raw, i);
    if (end == null) return false;
    i = end - 1;
  }
  return true;
}

// Call arguments; a quoted string may hold `)`, e.g. a heading
// "Usability (optional, RQ1b)".
const _callArgs = r'\((?:"(?:\\.|[^"\\])*"|[^)"])*\)';

String _inlinePreview(String source) {
  var value = source.replaceAll(issueStatusMetadata, '');
  for (final pattern in [
    RegExp(
      '#(?:tylog|anthorum)\\.(?:ref-note|date-ref|attachment)$_callArgs'
      r'\[([^\]]*)\]',
    ),
    RegExp(
      '#link$_callArgs'
      r'\[([^\]]*)\]',
    ),
    RegExp(r'#(?:strong|emph)\[([^\]]*)\]'),
    // Generic labelled call, e.g. #footnote[…] or #custom(...)[…].
    RegExp(
      '#[A-Za-z][A-Za-z0-9_.-]*(?:$_callArgs)?'
      r'\[([^\]]*)\]',
    ),
  ]) {
    value = value.replaceAllMapped(pattern, (match) => match.group(1)!);
  }
  value = value
      .replaceAllMapped(
        RegExp(r'#(?:tylog|anthorum)\.tag\("((?:\\.|[^"])*)"\)'),
        (match) => unescapeTypstString(match.group(1)!),
      )
      // Only a citation `@key` at a break loses its `@`; an email's `@domain`
      // (preceded by a word char or an escaping `\`) is kept intact.
      .replaceAllMapped(
        RegExp(r'(^|[\s\[(])@([A-Za-z0-9_.:+-]*[A-Za-z0-9_+-])'),
        (match) => '${match.group(1)}${match.group(2)}',
      )
      .replaceAllMapped(RegExp(r'#cite\(([^)]*)\)'), (match) => match.group(1)!)
      // Legacy `[[wiki]]` links show as their target text.
      .replaceAllMapped(RegExp(r'\[\[([^\]]+)\]\]'), (match) => match.group(1)!)
      .replaceAll(RegExp(r'#image\([^)]*\)'), 'Image');
  return unescapeMarkup(value).trimRight();
}

final issueStatusMetadata = RegExp(
  r'#metadata\(\(\s*(?:"tylog-issue-status"\s*:\s*"(?:todo|doing|done|cancelled)"|"tylog-issue-gh"\s*:\s*\d+)\s*,?\s*\)\)',
);

String issuePreview(String source) {
  var readable = source.replaceFirst(
    RegExp(r'^\s*(?:(?:\\-|[-+*]|\d+\.)\s+)?(?:\d{1,2}:\d{2}\s+)?'),
    '',
  );
  // Board context supplies the project and marker; keep their reference
  // titles out of the readable issue text (the marker is shown as a chip).
  readable = readable.replaceFirst(
    RegExp(
      r'^(?:#(?:tylog|anthorum)\.ref-note\("(?:\\.|[^"])*"\)\[[^\]]*\]\s*)+',
    ),
    '',
  );
  final preview = _inlinePreview(readable).trim();
  return preview.isEmpty ? 'Issue' : preview;
}

String? _namedString(String source, String name) {
  final match = RegExp('$name\\s*:\\s*"((?:\\\\.|[^"])*)"').firstMatch(source);
  return match == null ? null : unescapeTypstString(match.group(1)!);
}

int _bodyStart(String source) {
  final match = RegExp(
    r'#show\s*:\s*(?:tylog|anthorum)\.note\.with\s*\(',
  ).firstMatch(source);
  if (match == null) return 0;
  final open = source.indexOf('(', match.start);
  final end = parenEnd(source, open);
  if (end == null) return 0;
  var cursor = end;
  while (cursor < source.length &&
      (source.codeUnitAt(cursor) == 10 || source.codeUnitAt(cursor) == 13)) {
    cursor++;
  }
  return cursor;
}

/// A [MagicRequest.value] of this means "remove the highlight" for
/// [MagicAction.highlight] — distinct from a null/empty value, which applies
/// Typst's default fill (see `AnthorumEditingController.applyMagic` and
/// [applyMagicEdit] below). Lives here rather than in `document_model.dart`
/// because it's a `MagicRequest.value` protocol constant, arguably its home
/// either way — `rich_editor.dart` imports this file, so `document_model.dart`
/// (a `part of rich_editor.dart`) sees it fine, and every direct importer of
/// `controlled_editor.dart` (e.g. `app_mobile.dart`) does too.
const kHighlightNone = 'none';

enum MagicAction {
  noteLink,
  mention,
  tag,
  task,
  date,
  time,
  project,
  citation,
  attachment,
  audio,
  heading,
  bold,
  italic,
  strike,
  underline,
  mono,
  highlight,
  table,
  equation,
  report,
  articles,
  draft,
  block,
  photo,
  list,
}

/// Plain words for an error that Typst help can't explain, or null for a
/// normal compile error. Either the engine itself is missing from this install
/// (the raw dlopen text means nothing to a person), or it stopped a page that
/// takes too much (packages/typst_flutter/rust/src/limits.rs has these texts).
String? plainTypstError(String error) {
  if (error.contains('Failed to load dynamic library') ||
      error.contains('dlopen failed')) {
    return 'This copy of Anthorum is missing its Typst engine, so it can\'t '
        'show or export pages as PDF. Install Anthorum again.';
  }
  for (final reason in const [
    'This page needs too much memory to draw',
    'This page takes too long to draw',
  ]) {
    if (error.contains(reason)) {
      return '$reason, so Anthorum stopped. Your text is safe and you can '
          'still edit it. Look for a very long loop or a huge formula or '
          'table.';
    }
  }
  return null;
}

String? deterministicTypstFix(String error, String source) {
  final match = RegExp(r'unknown variable:\s*([^\s]+)').firstMatch(error);
  if (match == null) return null;
  final word = match.group(1)!;
  if (!source.contains('#$word')) return null;
  return 'Typst treats #$word as code. Use $word for plain text, '
      r'\#'
      '$word for a literal hashtag, or #$helperName.tag("$word") for a tag.';
}

class MagicRequest {
  const MagicRequest({
    required this.action,
    this.value,
    this.id,
    this.due,
    this.project,
    this.kind,
    this.rows = 2,
    this.columns = 2,
    this.replaceSelection = false,
    this.heading,
    this.label,
  });

  final MagicAction action;
  final String? value;
  final String? id;
  final String? due;
  final String? project;
  final String? kind;
  final int rows;
  final int columns;

  /// The selection is typed trigger text (`[[query`, `@query`) to be replaced
  /// wholesale by [value] — never used as the snippet body. Lets the mention
  /// popup swap trigger for reference in one atomic edit instead of a
  /// delete-then-insert pair with a revert window between them.
  final bool replaceSelection;

  /// A note link to one section ([heading]) or marked passage ([label]).
  final String? heading;
  final String? label;
}

class SourceEdit {
  const SourceEdit({required this.text, required this.selection});

  final String text;
  final TextSelection selection;
}

String imageAttachmentSource(
  String path, {
  int width = 60,
  String align = 'center',
}) =>
    '#$helperName.attachment(${typstString(path)}, kind: "image")[#align($align, image(${typstString(path)}, width: $width%))]';

/// [text] as markup that shows the same characters.
String _shown(String text) => escapeMarkup(text, tilde: true);

SourceEdit applyMagicEdit(
  String source,
  TextSelection selection,
  MagicRequest request,
) {
  final start = selection.isValid ? selection.start : source.length;
  final end = selection.isValid ? selection.end : source.length;
  // Under replaceSelection the selected text is the trigger being replaced,
  // not content — snippet bodies must come from the request's value.
  final selected = request.replaceSelection ? '' : source.substring(start, end);
  final value = request.value?.trim();
  final replacement = switch (request.action) {
    MagicAction.noteLink || MagicAction.project =>
      '#$helperName.ref-note(${typstString(request.id ?? value ?? selected)}'
          '${request.heading == null ? '' : ', heading: ${typstString(request.heading!)}'}'
          '${request.label == null ? '' : ', label: ${typstString(request.label!)}'})[${_shown(selected.isEmpty ? value ?? '' : selected)}]',
    // Same shape as noteLink: the old '@'-prefixed body was a second on-disk
    // spelling of the same reference that previews had to strip again.
    // Existing notes keep their '@Title' bodies; only new insertions change.
    MagicAction.mention =>
      '#$helperName.ref-note(${typstString(request.id ?? value ?? selected)})[${_shown(value ?? selected)}]',
    MagicAction.tag => '#$helperName.tag(${typstString(value ?? selected)})',
    // The body is the user's own Typst markup, checked for balanced brackets.
    MagicAction.draft => '#draft[${value ?? _shown(selected)}]',
    MagicAction.task => taskSnippet(
      id: request.id ?? 'task',
      text: value ?? selected,
      due: request.due,
      project: request.project,
    ),
    MagicAction.date =>
      '#$helperName.date-ref(${typstString(value ?? selected)})[${_shown(selected.isEmpty ? value ?? '' : selected)}]',
    MagicAction.time => value ?? localTime(DateTime.now()),
    MagicAction.citation => '@${_citationKey(value ?? selected)}',
    MagicAction.attachment when request.kind == 'image' =>
      imageAttachmentSource(value ?? ''),
    MagicAction.attachment || MagicAction.audio =>
      '#$helperName.attachment(${typstString(value ?? '')}, kind: ${typstString(request.kind ?? 'file')})[${_shown(selected.isEmpty ? value?.split('/').last ?? '' : selected)}]',
    MagicAction.heading =>
      '= ${_shown(selected.isEmpty ? value ?? '' : selected)}',
    MagicAction.bold => '#strong[${_shown(selected)}]',
    MagicAction.italic => '#emph[${_shown(selected)}]',
    MagicAction.strike => '#strike[${_shown(selected)}]',
    MagicAction.underline => '#underline[${_shown(selected)}]',
    // Raw Typst content is literal — no escapeMarkup escaping inside.
    MagicAction.mono => '`$selected`',
    MagicAction.highlight => switch (value) {
      null || '' => '#highlight[${_shown(selected)}]',
      // Source mode has nothing to "remove" from a plain insert; emit the
      // selected text unwrapped as the closest honest equivalent.
      kHighlightNone => _shown(selected),
      _ => '#highlight(fill: $value)[${_shown(selected)}]',
    },
    MagicAction.table => _tableSnippet(request.rows, request.columns),
    // Spaces inside the dollars: a formula on its own line, in display size.
    MagicAction.equation =>
      '\$ ${(selected.isEmpty ? value ?? '' : selected).trim()} \$',
    MagicAction.list => '- ${_shown(selected)}',
    // A photo is added as an attachment.
    MagicAction.photo || MagicAction.report || MagicAction.articles => '',
    MagicAction.block => value ?? selected,
  };
  if (request.action == MagicAction.attachment &&
      (request.kind == 'image' || request.kind == 'audio')) {
    final inList = parseControlledTypst(source).blocks.any(
      (block) =>
          block.kind == ControlledBlockKind.list &&
          start >= block.start &&
          start <= block.end,
    );
    if (!inList) {
      final before = source.substring(0, start);
      final after = source.substring(end);
      final leading = before.isEmpty || before.endsWith('\n\n')
          ? ''
          : before.endsWith('\n')
          ? '\n'
          : '\n\n';
      final trailing = after.isEmpty || after.startsWith('\n\n')
          ? ''
          : after.startsWith('\n')
          ? '\n'
          : '\n\n';
      return SourceEdit(
        text: '$before$leading$replacement$trailing$after',
        selection: TextSelection.collapsed(
          offset: start + leading.length + replacement.length + trailing.length,
        ),
      );
    }
  }
  if (const {
    MagicAction.task,
    MagicAction.table,
    MagicAction.equation,
    MagicAction.heading,
    MagicAction.list,
  }.contains(request.action)) {
    final before = source.substring(0, start);
    final after = source.substring(end).replaceFirst(RegExp(r'^\n+'), '');
    final prefix = before.isEmpty
        ? ''
        : before.endsWith('\n\n')
        ? ''
        : before.endsWith('\n')
        ? '\n'
        : '\n\n';
    final inserted = '$prefix$replacement\n\n';
    // A heading and a list item are typed on in their own line.
    final stays = const {
      MagicAction.heading,
      MagicAction.list,
    }.contains(request.action);
    return SourceEdit(
      text: '$before$inserted$after',
      selection: TextSelection.collapsed(
        offset: start + inserted.length - (stays ? 2 : 0),
      ),
    );
  }
  // A `#` call glued to a bare URL is swallowed by Typst's autolink and the
  // whole note stops compiling (2026-11-12 daily, W45.25).
  final pad =
      replacement.startsWith('#') &&
          RegExp(r'\S*://\S*$').hasMatch(source.substring(0, start))
      ? ' '
      : '';
  final text = source.replaceRange(start, end, '$pad$replacement');
  final at = start + pad.length;
  final offset = switch (request.action) {
    MagicAction.bold when selected.isEmpty => at + '#strong['.length,
    MagicAction.italic when selected.isEmpty => at + '#emph['.length,
    MagicAction.strike when selected.isEmpty => at + '#strike['.length,
    MagicAction.underline when selected.isEmpty => at + '#underline['.length,
    MagicAction.mono when selected.isEmpty => at + '`'.length,
    // Prefix length must match whatever branch above actually emitted — a
    // `fill:` argument makes '#highlight[' the wrong length and would leave
    // the caret inside the argument list instead of the (empty) body.
    MagicAction.highlight when selected.isEmpty =>
      at +
          switch (value) {
            null || '' => '#highlight['.length,
            kHighlightNone => 0,
            _ => '#highlight(fill: $value)['.length,
          },
    _ => at + replacement.length,
  };
  return SourceEdit(
    text: text,
    selection: TextSelection.collapsed(offset: offset),
  );
}

String taskSnippet({
  required String id,
  required String text,
  String? due,
  String? project,
  String? assignee,
}) =>
    '#$helperName.task(\n'
    '  id: ${typstString(id)},\n'
    '  text: ${typstString(text)},\n'
    '  due: ${due == null ? 'none' : typstString(due)},\n'
    '  project: ${project == null ? 'none' : typstString(project)},\n'
    '${assignee == null ? '' : '  assignees: (${typstString(assignee)},),\n'}'
    ')';

String _tableSnippet(int rows, int columns) {
  // A real header row: the grid editor reads the first row as column names.
  // The top-left cell starts empty (the owner, 2026-12-13): a new table reads as
  // a matrix, row labels down column 1 and column labels along row 1.
  final names = [
    '[]',
    for (var c = 2; c <= columns; c++) '[Column $c]',
  ].join(', ');
  final cells = List.filled(rows * columns, '[]').join(', ');
  return '#table(columns: $columns, table.header($names), $cells)';
}

/// The lines of a table in plain text, without empty ones.
List<String> _tableLines(String text) => [
  for (final line in text.replaceAll('\r', '').split('\n'))
    if (line.trim() case final trimmed when trimmed.isNotEmpty) trimmed,
];

/// Without the dash of a list item.
String _withoutBullet(String line) => line.replaceFirst(RegExp(r'^[-*] '), '');

/// One line split into cells; `\|` in a cell is a pipe of its text.
List<String> _tableCells(String line, String separator) {
  if (separator != '|') {
    return [for (final cell in line.split(separator)) cell.trim()];
  }
  final cells = [
    for (final cell in line.split(RegExp(r'(?<!\\)\|')))
      cell.trim().replaceAll(r'\|', '|'),
  ];
  // The pipes around the row are not cells.
  if (cells.length > 1 && cells.first.isEmpty) cells.removeAt(0);
  if (cells.length > 1 && cells.last.isEmpty) cells.removeLast();
  return cells;
}

final _tableRule = RegExp(r'^:?-{3,}:?$');

/// [rows] as the source of one Typst table; with [header] the first row is
/// bold. A short row is padded with empty cells.
String _rowsSource(List<List<String>> rows, int columns, {bool header = true}) {
  String row(List<String> values, {required bool bold}) => [
    for (var i = 0; i < columns; i++)
      switch (i < values.length ? values[i] : '') {
        '' => '[]',
        final value when bold =>
          '[*${escapeMarkup(value, tilde: true, marked: true)}*]',
        final value => '[${_shown(value)}]',
      },
  ].join(', ');
  return [
    '#table(',
    '  columns: $columns,',
    for (final (i, values) in rows.indexed)
      '  ${row(values, bold: header && i == 0)},',
    ')',
  ].join('\n');
}

/// A Markdown pipe table (a header row, a `---` row, then data rows) as the
/// source of one Typst table with a bold header row, else null. Leading and
/// trailing pipes are optional; a short row is padded with empty cells.
String? markdownTableSource(String text) {
  final lines = _tableLines(text);
  // Header and rule need a pipe; a body row may be a bare cell, as in GFM.
  if (lines.length < 2 || lines.take(2).any((line) => !line.contains('|'))) {
    return null;
  }
  final rows = [for (final line in lines) _tableCells(line, '|')];
  final columns = rows.first.length;
  if (columns < 2 ||
      rows[1].length != columns ||
      !rows[1].every(_tableRule.hasMatch)) {
    return null;
  }
  final kept = [rows.first, ...rows.skip(2)];
  // A longer row keeps its text: the table gets a column more.
  return _rowsSource(
    kept,
    kept.fold(columns, (most, row) => row.length > most ? row.length : most),
  );
}

String _citationKey(String value) {
  // Typst label charset; Better BibTeX keys commonly contain ':' and '.'.
  final key = value.trim();
  if (!RegExp(r'^[A-Za-z0-9_.:-]+$').hasMatch(key)) {
    throw ArgumentError.value(value, 'value', 'Invalid citation key');
  }
  return key;
}

String localTime(DateTime time) =>
    '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

/// The separator every non-empty line of [text] shares (`|`, tab, `;`, `:`,
/// `,`, first match wins), splitting each line into the same 2+ cells; else null.
String? detectTableSeparator(String text) {
  final lines = [for (final line in _tableLines(text)) _withoutBullet(line)];
  if (lines.length < 2) return null;
  for (final separator in ['|', '\t', ';', ':', ',']) {
    if (!lines.every((line) => line.contains(separator))) continue;
    final rows = [for (final line in lines) _tableCells(line, separator)]
      ..removeWhere((row) => row.every(_tableRule.hasMatch));
    if (rows.isEmpty) continue;
    final count = rows.first.length;
    if (count >= 2 && rows.every((row) => row.length == count)) {
      return separator;
    }
  }
  return null;
}

/// Lines of [text] split on [separator] as one Typst table; with [header]
/// the first line is a bold header row.
String delimitedTableSource(
  String text,
  String separator, {
  required bool header,
}) {
  final rows = [
    for (final line in _tableLines(text))
      _tableCells(_withoutBullet(line), separator),
  ]..removeWhere((row) => row.every(_tableRule.hasMatch));
  final columns = rows.fold(0, (most, row) => max(most, row.length));
  return _rowsSource(rows, columns, header: header);
}
