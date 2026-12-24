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

/// The links of a stored link field one by one, as written: each keeps the
/// words after it (`[[id|Name]] married 1998, divorced 2015`), and a bare name
/// beside a link stands for itself. [value] is what goes back into the note.
List<({Object value, String text})> _storedLinks(Object? stored) => [
  for (final item in stored is List ? stored : [?stored])
    if (item is! String || '[['.allMatches(item).length < 2 && stored is List)
      (value: item as Object, text: '$item')
    else
      for (final match in _storedLink.allMatches(item))
        if (match[0]!.trim() case final part when part.isNotEmpty)
          (value: part, text: part),
];

/// A link with the words after it, commas included when a number follows; or
/// a name.
final _storedLink = RegExp(
  r'\[\[[\s\S]*?\]\](?:(?!\[\[)[^,]|,(?=(?:(?!\[\[)[^,])*\d))*'
  r'|(?:(?!\[\[)[^,])+',
);

/// What to store after a person changed a link field from the text [before] to
/// [after], or [removeProperty]. [stored] is what the note holds, which can be
/// more than the field showed: only the change is made to it.
Object? changedLinks(
  Object? stored,
  TableColumn column, {
  required String before,
  required String after,
  ResolveLink? resolve,
}) {
  Set<String> targets(String text) => {
    for (final link in entityLinks(text))
      resolve?.call(link.target)?.id ?? link.target,
  };
  final held = stored is String && !stored.contains('[[')
      ? [if (stored.trim().isNotEmpty) (value: stored, text: stored)]
      : _storedLinks(stored);
  final shown = targets(before);
  final wanted = targets(after);
  final removed = shown.difference(wanted);
  final there = {for (final item in held) ...targets(item.text)};
  final added = [
    for (final link in entityLinks(after))
      if (targets('[[${link.target}]]').single case final id
          when !shown.contains(id) && !there.contains(id))
        entityLinkText(link.target, link.label ?? ''),
  ];
  // In a field for one link the new one takes the place of the old.
  final replaces = !column.multiple && held.length < 2 && added.isNotEmpty;
  final links = <Object>[
    if (!replaces)
      for (final item in held)
        if (targets(item.text).intersection(removed).isEmpty) item.value,
    ...added,
  ];
  if (links.isEmpty) return removeProperty;
  return column.multiple || stored is List || links.length > 1
      ? links
      : links.single;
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
