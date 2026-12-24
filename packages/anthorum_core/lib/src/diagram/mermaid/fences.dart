import 'dart:convert';

import '../../models.dart';
import '../board_print.dart';
import '../family_layout.dart';
import '../family_notes.dart';
import '../board_source.dart';
import 'flowchart.dart';
import 'mermaid_board.dart';
import 'parse.dart';

typedef MermaidFence = ({int index, String body, int endOffset});
List<MermaidFence> mermaidFences(String text) {
  final fences = <MermaidFence>[];
  // Logseq imports put fences inside list items: `- ```mermaid` ... `  ````.
  final fenceLine = RegExp(r'^[ \t]*(?:[-+*][ \t]+)?(`{3,})([^`]*)$');
  int? outerLength;
  int? innerLength;
  var isMermaid = false;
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
      final length = match.group(1)!.length;
      final info = match.group(2)!;
      if (outerLength == null) {
        outerLength = length;
        isMermaid = RegExp(r'^mermaid[ \t]*$').hasMatch(info);
        bodyStart = nextLine;
      } else if (innerLength != null) {
        if (info.isEmpty && length >= innerLength) innerLength = null;
      } else if (info.isEmpty && length >= outerLength) {
        if (isMermaid) {
          var bodyEnd = lineStart;
          if (bodyEnd > bodyStart && text.codeUnitAt(bodyEnd - 1) == 10) {
            bodyEnd--;
            if (bodyEnd > bodyStart && text.codeUnitAt(bodyEnd - 1) == 13) {
              bodyEnd--;
            }
          }
          fences.add((
            index: fences.length,
            body: text.substring(bodyStart, bodyEnd),
            endOffset: nextLine,
          ));
        }
        outerLength = null;
      } else if (isMermaid && info.isNotEmpty) {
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

/// [source] with each top-level ```` ```mermaid ```` fence replaced by its
/// drawing (laid out like the board it converts to), for the preview and
/// the note's PDF; the stored note keeps the Mermaid text. A fence that does
/// not parse stays as text.
/// A note's diagrams as drawings for print and preview: each ```mermaid
/// fence, and, when [notes] is given, each ```family fence naming a person
/// (`[[person-id]]` or the bare id) becomes that person's family tree. A
/// fence that doesn't parse, or names no known person, stays as it is.
String withMermaidDrawings(String source, {Iterable<NoteRef>? notes}) {
  final fence = RegExp(
    r'^```(mermaid|family)[ \t]*\r?\n([\s\S]*?)\r?\n```[ \t]*$',
    multiLine: true,
  );
  var replaced = false;
  String draw(Map<String, Object?> data) {
    replaced = true;
    return '#tylog-board(json(bytes(${typstStringLiteral(jsonEncode(data))})), page: none)';
  }

  final transformed = source.replaceAllMapped(fence, (match) {
    final body = match.group(2)!;
    if (match.group(1) == 'family') {
      if (notes == null) return match.group(0)!;
      final id =
          RegExp(r'\[\[([^\[\]|]+)').firstMatch(body)?.group(1)?.trim() ??
          body.trim();
      if (id.isEmpty || !notes.any((n) => n.id == id)) return match.group(0)!;
      final family = familyOf(id, notes);
      String title(String ref) => family.titles[ref] ?? ref;
      final board = familyBoard(
        family.people,
        titleOf: title,
        extras: family.extras,
      );
      final data = boardDiagramData(board, titleOf: title);
      return draw({...data, 'title': '${title(id)} family tree'});
    }
    try {
      final board = mermaidBoard(parseMermaid(body));
      return draw(boardDiagramData(board, titleOf: (ref) => ref));
    } on MermaidParseError {
      return match.group(0)!;
    }
  });
  if (!replaced) return source;
  return '#import "@preview/anthorum-diagram:0.1.0": board as tylog-board\n$transformed';
}
