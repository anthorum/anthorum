import 'dart:convert';
import 'dart:typed_data';

import '../typst_brackets.dart' show inlineCallEnd;

/// True when `#draft[body]` closes exactly at its own final `]`.
bool draftBodyBalanced(String body) {
  final call = '#draft[$body]';
  return inlineCallEnd(call, 0) == call.length;
}

/// The project file (relative to the main directory) that defines
/// `#let draft(`, or null when the project has none.
String? draftTemplate(Map<String, Uint8List> files) {
  for (final entry in files.entries) {
    if (entry.key.startsWith('/') || !entry.key.endsWith('.typ')) continue;
    final text = utf8.decode(entry.value, allowMalformed: true);
    if (RegExp(r'^#let draft\(', multiLine: true).hasMatch(text)) {
      return entry.key;
    }
  }
  return null;
}

/// How the file at [fileRel] imports [templateRel] (both relative to the
/// project's main directory).
String draftImportPath(String fileRel, String templateRel) =>
    '${'../' * (fileRel.split('/').length - 1)}$templateRel';

/// [source] with `#import "<importPath>": draft` after its leading imports,
/// unchanged when it already imports `draft`.
String withDraftImport(String source, String importPath) {
  if (RegExp(
    r'^#import\s+"[^"]*"\s*:[^\n]*\bdraft\b',
    multiLine: true,
  ).hasMatch(source)) {
    return source;
  }
  final line = '#import "$importPath": draft';
  var end = -1;
  var offset = 0;
  for (final text in source.split('\n')) {
    final trimmed = text.trim();
    if (trimmed.startsWith('#import')) {
      end = offset + text.length;
    } else if (trimmed.isNotEmpty && !trimmed.startsWith('//')) {
      break;
    }
    offset += text.length + 1;
  }
  return end < 0
      ? '$line\n\n$source'
      : '${source.substring(0, end)}\n$line${source.substring(end)}';
}
