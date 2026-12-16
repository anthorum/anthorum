import 'column_types.dart';
import 'table_data.dart';

/// One link of an entity cell. [target] is a note id, a title or an alias;
/// [label] is the text after the first `|`, or null when there is none.
typedef EntityLink = ({String target, String? label});
typedef ResolveLink = ({String id, String title})? Function(String target);

final _entityLinkPattern = RegExp(
  r'\[\[((?:(?!\]\]|\|)[\s\S])*)(?:\|((?:(?!\]\])[\s\S])*))?\]\]',
);

/// The links in an entity cell's text.
List<EntityLink> entityLinks(String text) {
  if (!text.contains('[[')) {
    final target = text.trim();
    return target.isEmpty ? [] : [(target: target, label: null)];
  }
  final links = <EntityLink>[];
  for (final match in _entityLinkPattern.allMatches(text)) {
    final target = match[1]!.trim();
    if (target.isEmpty) continue;
    final label = match[2]?.trim();
    links.add((
      target: target,
      label: label == null || label.isEmpty ? null : label,
    ));
  }
  return links;
}

/// The link text for note [id], labelled with [title] cleaned for a header string.
String entityLinkText(String id, String title) {
  final label = title
      .replaceAll('[', '(')
      .replaceAll(']', ')')
      .replaceAll('`', "'")
      .replaceAll(RegExp(r'/+'), '/')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return label.isEmpty ? '[[$id]]' : '[[$id|$label]]';
}

/// [text] with the link to note [id] (labelled [title]) added. A column that
/// allows one link gets exactly that link; a column that allows several gets
/// it appended, unless a link to [id] is already there.
String linkAdded(String text, TableColumn column, String id, String title) {
  final added = entityLinkText(id, title);
  if (!column.multiple) return added;
  final links = entityLinks(text);
  final result = links.map((link) {
    if (link.target == id) return added;
    return link.label == null
        ? '[[${link.target}]]'
        : '[[${link.target}|${link.label}]]';
  }).toList();
  if (!links.any((link) => link.target == id)) result.add(added);
  return result.join(', ');
}

/// [text] without its links to [target].
String linkRemoved(String text, String target) => entityLinks(text)
    .where((link) => link.target != target)
    .map(
      (link) => link.label == null
          ? '[[${link.target}]]'
          : '[[${link.target}|${link.label}]]',
    )
    .join(', ');

/// What an entity cell shows: each link's label (its target when there is no
/// label), joined with ", ".
String entityDisplay(String text) =>
    entityLinks(text).map((link) => link.label ?? link.target).join(', ');

final class RemoveProperty {
  const RemoveProperty();
}

/// Returned by [storedValue] for empty text: delete the property.
const removeProperty = RemoveProperty();

String cellText(Object? stored, TableColumn column, {ResolveLink? resolve}) {
  if (stored == null) return '';
  if (column.type == ColumnType.entity && resolve != null) {
    final items = stored is List ? stored : [stored];
    return items
        .expand((item) => entityLinks(item.toString()))
        .map((link) {
          final resolved = resolve(link.target);
          if (resolved != null) {
            return entityLinkText(resolved.id, resolved.title);
          }
          return link.label == null
              ? '[[${link.target}]]'
              : '[[${link.target}|${link.label}]]';
        })
        .join(', ');
  }
  if (stored is List) return stored.map((v) => cellText(v, column)).join(', ');
  if (stored is String && column.type == ColumnType.entity) {
    final matches = RegExp(
      r'\[\[([^\]|]+)(?:\|[^\]]*)?\]\]',
    ).allMatches(stored);
    if (matches.isNotEmpty) return matches.map((m) => m[1]!).join(', ');
  }
  return stored.toString();
}

Object? storedValue(String text, TableColumn column, {Object? previous}) {
  if (text.trim().isEmpty) return removeProperty;
  final multiple = column.multiple || previous is List;
  if (column.type == ColumnType.entity) {
    final links = entityLinks(
      text,
    ).map((link) => entityLinkText(link.target, link.label ?? '')).toList();
    // Text with no usable link (`[[|x]]`) must not leave an empty list behind.
    if (links.isEmpty) return removeProperty;
    return multiple ? links : links.first;
  }
  if (multiple || column.type == ColumnType.multiSelect) {
    final items = splitMultiSelect(text);
    if (previous is List && previous.isNotEmpty) {
      if (previous.every((item) => item is num)) {
        return items.map((item) {
          final n = num.tryParse(item);
          return n != null && '$n' == item ? n : item;
        }).toList();
      }
      if (previous.every((item) => item is bool)) {
        return items
            .map(
              (item) => switch (item) {
                'true' => true,
                'false' => false,
                _ => item,
              },
            )
            .toList();
      }
    }
    return items;
  }
  if (column.type == ColumnType.number &&
      (previous == null || previous is num)) {
    final n = num.tryParse(text);
    if (n != null && '$n' == text) return n;
  }
  if (column.type == ColumnType.checkbox &&
      (previous == null || previous is bool)) {
    if (text == 'true') return true;
    if (text == 'false') return false;
  }
  return text;
}
