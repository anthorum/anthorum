/// Links to notes written as `[[id|Title]]` in a header or a table cell.
library;

/// One link of an entity cell. [target] is a note id, a title or an alias;
/// [label] is the text after the first `|`, or null when there is none.
typedef EntityLink = ({String target, String? label});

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
