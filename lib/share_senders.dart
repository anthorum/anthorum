/// Who sent a shared file: the line in the note and the people chosen last.
library;

import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/values.dart';
import 'package:path_provider/path_provider.dart';

/// Adds a sender without replacing the existing body or its daily reference.
String addShareSender(String source, NoteRef person) {
  final line =
      'From: #$helperName.ref-note(${jsonEncode(person.id)})[${escapeMarkup(person.title)}]';
  final from = RegExp(r'^From:.*$', multiLine: true).firstMatch(source);
  if (from != null) {
    return source.replaceRange(from.end, from.end, '\n$line');
  }
  final comments = source.indexOf('== Comments');
  if (comments >= 0) {
    return source.replaceRange(comments, comments, '$line\n\n');
  }
  return '$source\n$line\n';
}

Future<File> _recentFile() async => File(
  '${(await getApplicationSupportDirectory()).path}/share-from-recent.json',
);

/// Recent senders per source app ('' = any app). The file was a plain list
/// before 0.36.0; that list is read as the any-app entry.
Future<Map<String, List<String>>> _readRecentMap() async {
  try {
    // Not as text: a damaged one would look like a file that can't be read.
    final bytes = await (await _recentFile()).readAsBytes();
    final data = jsonDecode(utf8.decode(bytes));
    if (data is List) return {'': data.whereType<String>().toList()};
    return {
      for (final e in (data as Map).entries)
        '${e.key}': (e.value as List).whereType<String>().toList(),
    };
  } on PathNotFoundException {
    return {};
  } on FileSystemException {
    rethrow;
  } catch (_) {
    return {}; // Damaged: started again.
  }
}

/// Up to 5 recent senders, newest first: those picked for [app] first, then
/// the any-app list.
Future<List<String>> readShareRecents({String? app}) async {
  final Map<String, List<String>> map;
  try {
    map = await _readRecentMap();
  } on FileSystemException {
    return const [];
  }
  return {...?map[app ?? ''], ...?map['']}.take(5).toList();
}

Future<void> rememberSharePerson(String id, {String? app}) async {
  final Map<String, List<String>> map;
  try {
    map = await _readRecentMap();
  } on FileSystemException {
    return; // The names from before are still in it.
  }
  List<String> bump(List<String>? list) =>
      [id, ...?list?.where((e) => e != id)].take(5).toList();
  map[''] = bump(map['']);
  if (app != null && app.isNotEmpty) map[app] = bump(map[app]);
  final file = await _recentFile();
  await writeFileAtomic(file, utf8.encode(jsonEncode(map)));
}
