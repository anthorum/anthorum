import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart'
    show emptyDailyTemplate, helperNameIn, identifiedCalls, renameHelperCalls;

/// Joins two pages of the same day that were never synced with each other:
/// both begin with the app's own first lines, and what was typed below them is
/// kept from both, [local] first, a blank line between. Null when the page is
/// not a day, a first line was changed, or both hold the same line, task or
/// passage: then they come from one page (devices that were paired before, a
/// lost sync record), and one below the other would hold its text twice.
///
/// Only when there is no copy of a common text: with one, a line that is missing
/// on one side may have been deleted there.
Uint8List? joinDayPages({
  required List<int> local,
  required List<int> remote,
  required String path,
}) {
  final template = emptyDailyTemplate(path);
  if (template == null) return null;
  final String mine, theirs;
  try {
    mine = utf8.decode(local);
    theirs = utf8.decode(remote);
  } on FormatException {
    return null;
  }
  // The first lines as this page's vault writes them.
  final head = renameHelperCalls(
    template,
    to: helperNameIn(mine),
  ).text.trimRight();
  String? body(String page) {
    if (page.contains('\r') || !(page == head || page.startsWith('$head\n'))) {
      return null;
    }
    return page
        .substring(head.length)
        .replaceFirst(RegExp(r'^(\s*\n)+'), '')
        .trimRight();
  }

  final a = body(mine), b = body(theirs);
  if (a == null || b == null) return null;
  if (a != b) {
    final keys = {for (final call in identifiedCalls(a)) call.key};
    if (identifiedCalls(b).any((call) => keys.contains(call.key))) return null;
    final lines = _ownLines(a);
    if (_ownLines(b).any(lines.contains)) return null;
  }
  final typed = {a, b}.where((text) => text.isNotEmpty).join('\n\n');
  return utf8.encode(typed.isEmpty ? '$head\n\n' : '$head\n\n$typed\n');
}

/// The lines of [body] that a person wrote. Two different tasks can share a
/// line of their call, and any two texts a bracket.
Set<String> _ownLines(String body) {
  final rest = StringBuffer();
  var at = 0;
  for (final (key: _, :call) in identifiedCalls(body)) {
    if (call.start < at) continue; // Inside the one before.
    rest.writeln(body.substring(at, call.start));
    at = call.end;
  }
  rest.write(body.substring(at));
  return {
    for (final line in const LineSplitter().convert('$rest'))
      if (RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(line)) line.trim(),
  };
}
