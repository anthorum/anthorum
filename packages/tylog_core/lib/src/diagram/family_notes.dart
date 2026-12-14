import '../models.dart';
import '../ontology.dart';
import '../scanner.dart' show LinkResolutionStatus, LinkResolver, foldPageName;
import 'family_layout.dart';

/// The people of one person's family tree, read from person pages.
typedef FamilyTreeData = ({
  List<FamilyPerson> people,
  FamilyExtras extras,
  Map<String, String> titles,

  /// Birth date as written (`born`), for people who have one.
  Map<String, String> born,

  /// People tagged `family-tree-unsure` (a doubtful reading or link).
  Set<String> unsure,
});

/// The tag that marks a doubtful person in a family tree.
const familyUnsureTag = 'family-tree-unsure';

/// Fields a person page uses for the family tree:
/// - `parents`: birth parents (links);
/// - `adoptive_parents`: adoptive parents (links), drawn dashed;
/// - `spouse`: the current spouse (one link; still read as a marriage);
/// A value may be a link (`[[id|Name]]`, `[[Title]]`) or a bare id, title or
/// alias, the same values the page's People chip resolves.
/// Logseq relation lines on a person page also count as partners:
/// `in relation with:: [[Name]]`, with `relation to me:: husband` (or wife,
/// partner, ex) giving the status.
/// - `partners`: every partnership, past and present. Each item is a link,
///   optionally followed by words (`[[id|Name]] divorced 2015`,
///   `[[id|Name]] married 1998, divorced 2015`), or a dictionary
///   `(person: "[[id|Name]]", status: "divorced", from: "1998", to: "2015")`.
///   Status words: married, divorced, separated, widowed, partner.
const familyFields = ['parents', 'adoptive_parents', 'spouse', 'partners'];

/// Logseq relation keys read as partners (keys as the scanner stores them).
const familyRelationFields = ['in_relation_with', 'relation_with', 'in_relationship_with'];

List<String> _links(Object? raw) => [
  for (final item in raw is List ? raw : [?raw])
    for (final m in RegExp(r'\[\[([^\[\]|]+)').allMatches('$item')) m[1]!.trim(),
];

/// Link targets, or the bare comma-separated values when there is no link.
List<String> _targets(Object? raw) => [
  for (final item in raw is List ? raw : [?raw])
    for (final part in item is String && !item.contains('[[') ? item.split(',') : [item])
      ...Ontology.slotValues(part, entity: true),
];

final _year = RegExp(r'\d{4}(?:-\d{2}(?:-\d{2})?)?');

/// One `partners` item as (partner id, status, from, to), or null without a
/// link.
(String, String, String?, String?)? familyPartnerItem(Object? item) {
  if (item is Map) {
    final who = _links(item['person'] ?? item['who'] ?? item['name']).firstOrNull;
    if (who == null) return null;
    String? text(Object? v) => v == null || '$v'.trim().isEmpty ? null : '$v'.trim();
    final status = (text(item['status'] ?? item['kind']) ?? '').toLowerCase();
    return (
      who,
      _status(status),
      text(item['from'] ?? item['married'] ?? item['start']),
      text(item['to'] ?? item['divorced'] ?? item['end'] ?? item['until']),
    );
  }
  final s = '$item';
  final who = _links(s).firstOrNull;
  if (who == null) return null;
  final words = s.replaceAll(RegExp(r'\[\[[^\]]*\]\]'), ' ').toLowerCase();
  final status = _status(words);
  final dates = [for (final m in _year.allMatches(words)) m[0]!];
  String? from, to;
  if (dates.length >= 2) {
    (from, to) = (dates[0], dates[1]);
  } else if (dates.length == 1) {
    // "divorced 2015" ends a partnership; "married 1998" starts one.
    final ending = const ['divorced', 'separated', 'widowed'].contains(status) &&
        !RegExp(r'married\s+' + dates.single).hasMatch(words);
    if (ending) {
      to = dates.single;
    } else {
      from = dates.single;
    }
  }
  return (who, status, from, to);
}

/// A `partners` item without a link: the name before any comma or status
/// words ("Jane Roe, divorced 2015"), when it names a person.
(String, String, String?, String?)? _barePartner(
  Object? item,
  List<String> Function(Object?) ids,
) {
  if (item is! String || item.contains('[[')) return null;
  final name = item.split(',').first.replaceFirst(
    RegExp(r'\s+\(?\b(married|divorced|separated|widowed|partner|ex)\b.*$', caseSensitive: false),
    '',
  ).trim();
  final id = ids(name).firstOrNull;
  if (id == null) return null;
  final rest = item.substring(item.indexOf(name) + name.length);
  final p = familyPartnerItem('[[$id]]$rest');
  return p == null ? null : (name, p.$2, p.$3, p.$4);
}

String _status(String words) {
  if (RegExp(r'divorc|\bex\b').hasMatch(words)) return 'divorced';
  if (words.contains('separat')) return 'separated';
  if (words.contains('widow')) return 'widowed';
  if (words.contains('married') || words.contains('husband') || words.contains('wife')) return 'married';
  if (words.contains('partner')) return 'partner';
  return '';
}

/// [personId] and every relative reachable through parents, adoptive
/// parents, spouses and partners (both ways), with their partnerships.
FamilyTreeData familyOf(String personId, Iterable<NoteRef> notes) {
  final byId = {for (final n in notes) if (n.id.isNotEmpty) n.id: n};
  final byPath = {for (final n in byId.values) n.path: n.id};
  final resolver = LinkResolver(byId.values);
  final byName = <String, String?>{};
  for (final n in byId.values) {
    for (final name in {n.title, ...n.aliases}.map(foldPageName)) {
      // Two people with one name: neither is meant.
      byName[name] = byName.containsKey(name) && byName[name] != n.id ? null : n.id;
    }
  }
  // An id, a `[[Title]]`, an alias or a file name, as links resolve; then a
  // name compared without case or accents, like the People chip.
  String? resolve(String target) {
    final r = resolver.resolve(target);
    if (r.status == LinkResolutionStatus.resolved) return byPath[r.path];
    return byName[foldPageName(target)];
  }

  List<String> idsOf(Object? raw) => [
    for (final t in _targets(raw)) ?resolve(t),
  ];

  (String, String, String?, String?)? resolved((String, String, String?, String?)? p) {
    if (p == null) return null;
    final id = resolve(p.$1);
    return id == null ? null : (id, p.$2, p.$3, p.$4);
  }

  List<(String, String, String?, String?)> partnersOf(NoteRef n) {
    final raw = n.properties['partners'];
    final relation = '${n.properties['relation_to_me'] ?? ''}'.toLowerCase();
    return [
      for (final item in raw is List ? raw : [?raw])
        // One string may hold several partners: each link starts one.
        for (final part in item is String ? item.split(RegExp(r'(?=\[\[)')) : [item])
          if (resolved(familyPartnerItem(part) ?? _barePartner(part, idsOf)) case final p?
              when p.$1 != n.id)
            p,
      for (final key in familyRelationFields)
        for (final id in idsOf(n.properties[key]))
          if (id != n.id) (id, _status(relation), null, null),
    ];
  }

  List<String> linked(NoteRef n) => [
    ...idsOf(n.properties['parents']),
    ...idsOf(n.properties['adoptive_parents']),
    ...idsOf(n.properties['spouse']),
    for (final p in partnersOf(n)) p.$1,
  ];
  // Links point both ways for the walk.
  final neighbours = <String, Set<String>>{};
  for (final n in byId.values) {
    for (final other in linked(n)) {
      if (!byId.containsKey(other)) continue;
      neighbours.putIfAbsent(n.id, () => {}).add(other);
      neighbours.putIfAbsent(other, () => {}).add(n.id);
    }
  }
  final seen = <String>{personId};
  final queue = [personId];
  while (queue.isNotEmpty) {
    for (final next in neighbours[queue.removeLast()] ?? const <String>{}) {
      if (seen.add(next)) queue.add(next);
    }
  }
  final ids = seen.where(byId.containsKey).toList()..sort();
  List<String> known(Object? raw) => idsOf(raw).where(seen.contains).toList();

  final partnerships = <String, FamilyPartnership>{};
  final adoptive = <String, List<String>>{};
  for (final id in ids) {
    final n = byId[id]!;
    final a = known(n.properties['adoptive_parents']);
    if (a.isNotEmpty) adoptive[id] = a;
    for (final (who, status, from, to) in partnersOf(n)) {
      if (!seen.contains(who)) continue;
      final pair = [id, who]..sort();
      final key = pair.join('+');
      final before = partnerships[key];
      // Written on both pages: keep what either side says.
      partnerships[key] = (
        a: pair[0],
        b: pair[1],
        status: status.isNotEmpty ? status : (before?.status ?? ''),
        from: from ?? before?.from,
        to: to ?? before?.to,
      );
    }
  }
  return (
    people: [
      for (final id in ids)
        (
          id: id,
          parents: known(byId[id]!.properties['parents']),
          spouse: known(byId[id]!.properties['spouse']).firstOrNull,
        ),
    ],
    extras: FamilyExtras(
      partnerships: [for (final k in partnerships.keys.toList()..sort()) partnerships[k]!],
      adoptiveParents: adoptive,
    ),
    titles: {for (final id in ids) id: byId[id]!.title},
    born: {
      for (final id in ids)
        if ('${byId[id]!.properties['born'] ?? ''}'.trim() case final b when b.isNotEmpty) id: b,
    },
    unsure: {for (final id in ids) if (byId[id]!.tags.contains(familyUnsureTag)) id},
  );
}
