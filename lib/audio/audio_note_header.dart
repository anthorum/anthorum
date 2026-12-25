import 'package:anthorum_core/scanner.dart';
import 'package:anthorum_core/values.dart' show typstString;

/// [source] with [alias] as its first other name, the one that is shown; empty
/// removes that one. Further names and the rest of the header stay as they are.
String withFirstAlias(String path, String source, String alias) {
  final aliases = [...scanNote(path, source).aliases];
  final name = alias.trim();
  if (aliases.isNotEmpty) aliases.removeAt(0);
  if (name.isNotEmpty) {
    aliases
      ..remove(name)
      ..insert(0, name);
  }
  if (aliases.isEmpty && scanNote(path, source).aliases.isEmpty) return source;
  return replaceNoteFields(source, {
    'aliases':
        '(${aliases.map(typstString).join(', ')}${aliases.isEmpty ? '' : ','})',
  });
}

/// [source] with or without [tag]; every other tag stays. Throws when the
/// header can't take it, so nobody is told that it was saved.
String withTag(String path, String source, String tag, {required bool on}) {
  final next = on
      ? updateNoteTags(source, add: [tag])
      : updateNoteTags(source, remove: tag);
  if (scanNote(path, next).tags.contains(tag) != on) {
    throw StateError('The tags of this note can not be changed here');
  }
  return next;
}
