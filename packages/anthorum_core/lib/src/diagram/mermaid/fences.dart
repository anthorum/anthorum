import 'dart:convert';

import '../../board.dart';
import '../../models.dart';
import '../board_print.dart';
import '../family_layout.dart';
import '../family_notes.dart';
import 'flowchart.dart';
import '../../habits.dart';
import 'chart.dart';
import 'parse.dart';
import '../../values.dart' show typstLineString;

typedef MermaidFence = ({int index, String body, int endOffset});
List<MermaidFence> mermaidFences(String text) => [
  for (final (index, fence) in _fences(
    text,
  ).where((f) => f.word == 'mermaid').indexed)
    (index: index, body: fence.body, endOffset: fence.endOffset),
];

/// A closed ```mermaid or ```family fence. [start] is at the opening
/// backticks, [end] after the closing ones, [endOffset] on the next line;
/// [prefix] is what stands before [start] on its line.
typedef _Fence = ({
  String word,
  String body,
  String prefix,
  int start,
  int end,
  int endOffset,
});

List<_Fence> _fences(String text) {
  final fences = <_Fence>[];
  // Logseq imports put fences inside list items: `- ```mermaid` ... `  ````.
  final fenceLine = RegExp(r'^([ \t]*(?:[-+*][ \t]+)?)(`{3,})([^`]*)$');
  int? outerLength;
  int? innerLength;
  String? word;
  var prefix = '';
  var start = 0;
  var bodyStart = 0;
  var lineStart = 0;

  while (lineStart < text.length) {
    final newline = text.indexOf('\n', lineStart);
    final lineEnd = newline == -1 ? text.length : newline;
    final nextLine = newline == -1 ? text.length : newline + 1;
    final contentEnd = lineEnd > lineStart && text.codeUnitAt(lineEnd - 1) == 13
        ? lineEnd - 1
        : lineEnd;
    final match = fenceLine.firstMatch(text.substring(lineStart, contentEnd));
    if (match != null) {
      final length = match.group(2)!.length;
      final info = match.group(3)!;
      final bare = info.trim().isEmpty;
      if (outerLength == null) {
        outerLength = length;
        word = RegExp(r'^(mermaid|family)[ \t]*$').firstMatch(info)?.group(1);
        prefix = match.group(1)!;
        start = lineStart + prefix.length;
        bodyStart = nextLine;
      } else if (innerLength != null) {
        if (bare && length >= innerLength) innerLength = null;
      } else if (bare && length >= outerLength) {
        if (word != null) {
          var bodyEnd = lineStart;
          if (bodyEnd > bodyStart && text.codeUnitAt(bodyEnd - 1) == 10) {
            bodyEnd--;
            if (bodyEnd > bodyStart && text.codeUnitAt(bodyEnd - 1) == 13) {
              bodyEnd--;
            }
          }
          fences.add((
            word: word,
            body: text.substring(bodyStart, bodyEnd),
            prefix: prefix,
            start: start,
            end: contentEnd,
            endOffset: nextLine,
          ));
        }
        outerLength = null;
      } else if (word != null && !bare) {
        innerLength = length;
      }
    }
    lineStart = nextLine;
  }
  return fences;
}

String linkBoardUnderFence(String text, int fenceIndex, String link) {
  final offset = mermaidFences(text)[fenceIndex].endOffset;
  if (offset < text.length) {
    final newline = text.indexOf('\n', offset);
    var lineEnd = newline == -1 ? text.length : newline;
    if (lineEnd > offset && text.codeUnitAt(lineEnd - 1) == 13) lineEnd--;
    if (text.substring(offset, lineEnd) == link) return text;
  }
  final separator = offset > 0 && text.codeUnitAt(offset - 1) != 10 ? '\n' : '';
  return '${text.substring(0, offset)}$separator$link\n${text.substring(offset)}';
}

/// The line written under a converted fence: a Typst link whose `board:` target
/// the app routes to the board screen; it prints as plain text.
String boardLinkLine(String id, String title) =>
    '#link("board:$id")[Board: $title]'; // shortcut: id/title are [A-Za-z0-9 -] by construction, no escaping

/// Types that lose their meaning when they are cut into blocks over pages, as
/// a big flowchart is: a message has to stay on its life lines.
const _inOnePiece = {
  'classDiagram',
  'classDiagram-v2',
  'stateDiagram',
  'stateDiagram-v2',
  'sequenceDiagram',
  'usecase',
  'usecase-beta',
  'gantt',
  'timeline',
};

/// [drawing] of [board] made to fit the text width and page in one piece, as
/// long as its text stays readable (half size, about 5 pt); else [drawing].
/// On a phone page it may get smaller: a message cut from its life lines says
/// less than small text, and the page can be zoomed.
String _scaled(Board board, String drawing) {
  final boxes = [
    for (final c in board.cards) (c.x, c.y, c.w, c.h),
    for (final f in board.frames) (f.x, f.y, f.w, f.h),
  ];
  if (boxes.isEmpty) return drawing;
  num edge(num Function((num, num, num, num)) of, bool most) =>
      boxes.map(of).reduce((a, b) => (a > b) == most ? a : b);
  final w = edge((b) => b.$1 + b.$3, true) - edge((b) => b.$1, false);
  final h = edge((b) => b.$2 + b.$4, true) - edge((b) => b.$2, false);
  if (w <= 0 || h <= 0) return drawing;
  final call = drawing.substring(1);
  final whole = call.replaceFirst(RegExp(r'page: none\)$'), 'page: "whole")');
  return '#layout(size => {\n'
      '  let room = if size.height.to-absolute() < 1e5pt { 0.85 * size.height / 1pt } else { 1e5 }\n'
      '  let fit = calc.min(1, size.width / 1pt / $w, room / $h)\n'
      '  if fit < (if size.width < 420pt { 0.25 } else { 0.5 }) { $call } else {\n'
      '    let drawn = $whole\n'
      '    let part = fit * ${w}pt / measure(drawn).width\n'
      '    block(breakable: false, pad(left: (size.width - fit * ${w}pt) / 2, '
      'scale(part * 100%, origin: top + left, reflow: true, drawn)))\n'
      '  }\n'
      '})';
}

/// Why a Mermaid text was not drawn, in words for the person who wrote it.
String mermaidProblem(MermaidParseError error) => switch (error.message) {
  'unsupported diagram' =>
    'This Mermaid type can\'t be drawn yet: ${error.text.split(RegExp(r'[\s:;]')).first}',
  'empty' => 'This Mermaid diagram is empty.',
  _ => 'Not drawn: Mermaid line ${error.line} is not clear: ${error.text}',
};

/// [source] with its diagrams as drawings, for the preview and the PDF (the
/// stored note keeps its text): each ```mermaid fence, laid out like the board
/// it converts to, and, when [notes] is given, each ```family fence naming a
/// person (`[[person-id]]` or the bare id) as that person's family tree. A
/// Mermaid fence that can't be drawn stays, with a line under it that says
/// why; a family fence that names no known person stays as it is. An empty
/// ```habits fence becomes year charts of the note's repeating tasks.
String withMermaidDrawings(String source, {Iterable<NoteRef>? notes}) {
  var usesPackage = false;
  String draw(Map<String, Object?> data) {
    usesPackage = true;
    return '#tylog-board(json(bytes(${typstLineString(jsonEncode(data))})), page: none)';
  }

  /// What replaces the fence written as [written], holding [body].
  String drawn(String word, String body, String written) {
    if (word == 'family') {
      if (notes == null) return written;
      final id =
          RegExp(r'\[\[([^\[\]|]+)').firstMatch(body)?.group(1)?.trim() ??
          body.trim();
      if (id.isEmpty || !notes.any((n) => n.id == id)) return written;
      final family = familyOf(id, notes);
      String title(String ref) => family.titles[ref] ?? ref;
      final board = familyBoard(family.people, extras: family.extras);
      final data = boardDiagramData(board, titleOf: title);
      return draw({...data, 'title': '${title(id)} family tree'});
    }
    try {
      final head = mermaidHeader(body);
      if (isMermaidChart(head.kind)) {
        return mermaidChartTypst(head.text, title: head.title ?? '');
      }
      final board = mermaidTextBoard(body);
      final data = boardDiagramData(board, titleOf: (ref) => ref);
      final own = board.title == 'Mermaid' ? '' : board.title;
      final drawing = draw({...data, 'title': own});
      final heading = own.isEmpty
          ? ''
          : '#align(center, strong(${typstLineString(own)}))\n';
      return _inOnePiece.contains(head.kind)
          ? '$heading${_scaled(board, drawing)}'
          : '$heading$drawing';
    } on MermaidParseError catch (error) {
      return '$written\n'
          '#text(size: 0.8em, fill: luma(110), '
          '${typstLineString(mermaidProblem(error))})';
    }
  }

  final text = withHabitCharts(source);
  final out = StringBuffer();
  var done = 0;
  for (final fence in _fences(text)) {
    // The body loses the fence's own indent, and what replaces the fence gets
    // it, so a drawing in a list item stays in that item.
    final indent = fence.prefix.replaceAll(RegExp(r'[^\t]'), ' ');
    final body = fence.body.replaceAll(
      RegExp('^[ \\t]{0,${indent.length}}', multiLine: true),
      '',
    );
    final written = text.substring(fence.start, fence.end);
    final result = drawn(fence.word, body, written);
    out.write(text.substring(done, fence.start));
    if (result == written) {
      out.write(written);
    } else if (result.startsWith(written)) {
      // Only the added line moves in; the note's own text stays as it is.
      out.write(written);
      out.write(result.substring(written.length).replaceAll('\n', '\n$indent'));
    } else {
      out.write(result.replaceAll('\n', '\n$indent'));
    }
    done = fence.end;
  }
  out.write(text.substring(done));
  final transformed = out.toString();
  if (!usesPackage) return transformed;
  return '#import "@preview/anthorum-diagram:0.1.0": board as tylog-board\n$transformed';
}
