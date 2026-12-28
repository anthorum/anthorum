import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart'
    show emptyDailyTemplate, helperNameIn, identifiedCalls, renameHelperCalls;

/// Joins two pages of the same day that were never synced with each other:
/// both begin with the app's own first lines, and what was typed below them is
/// kept from both, [local] first, a blank line between. Null when the page is
/// not a day, a first line was changed, or both hold the same task or passage.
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
  }
  final typed = {a, b}.where((text) => text.isNotEmpty).join('\n\n');
  return utf8.encode(typed.isEmpty ? '$head\n\n' : '$head\n\n$typed\n');
}
