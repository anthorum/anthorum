import 'package:anthorum_core/anthorum_core.dart';

/// [source] with ASCII-tree fences replaced by `tylog-tree` calls, for previews only.
String withTreeBlocks(String source) {
  final fence = RegExp(r'^```[^\n]*\n([\s\S]*?)\n```[ \t]*$', multiLine: true);
  var replaced = false;
  final transformed = source.replaceAllMapped(fence, (match) {
    final rows = parseAsciiTree(match.group(1)!);
    if (rows == null) return match.group(0)!;
    replaced = true;

    String quote(String value) =>
        '"${value.replaceAll('\\', '\\\\').replaceAll('"', '\\"')}"';

    final items = rows
        .map((row) {
          final comment = row.comment == null ? 'none' : quote(row.comment!);
          return '(${row.depth}, ${quote(row.name)}, $comment, ${row.isDir})';
        })
        .join(', ');
    return '#tylog-tree(($items))';
  });
  if (!replaced) return source;
  return '#import "@preview/anthorum-diagram:0.1.0": tree as tylog-tree\n$transformed';
}
