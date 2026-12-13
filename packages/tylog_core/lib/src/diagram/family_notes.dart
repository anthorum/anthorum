import '../models.dart';
import 'family_layout.dart';

/// The people of one person's family tree, read from person pages.
typedef FamilyTreeData = ({
  List<FamilyPerson> people,
  FamilyExtras extras,
  Map<String, String> titles,
});

/// Fields a person page uses for the family tree:
/// - `parents`: birth parents (links);
/// - `adoptive_parents`: adoptive parents (links), drawn dashed;
/// - `spouse`: the current spouse (one link; still read as a marriage);
/// - `partners`: every partnership, past and present. Each item is a link,
///   optionally followed by words (`[[id|Name]] divorced 2015`,
///   `[[id|Name]] married 1998, divorced 2015`), or a dictionary
///   `(person: "[[id|Name]]", status: "divorced", from: "1998", to: "2015")`.
///   Status words: married, divorced, separated, widowed, partner.
const familyFields = ['parents', 'adoptive_parents', 'spouse', 'partners'];

List<String> _links(Object? raw) => [
  for (final item in raw is List ? raw : [?raw])
    for (final m in RegExp(r'\[\[([^\[\]|]+)').allMatches('$item')) m[1]!.trim(),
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
  List<(String, String, String?, String?)> partnersOf(NoteRef n) {
    final raw = n.properties['partners'];
    return [
      for (final item in raw is List ? raw : [?raw])
        // One string may hold several partners: each link starts one.
        for (final part in item is String ? item.split(RegExp(r'(?=\[\[)')) : [item])
          if (familyPartnerItem(part) case final p? when byId.containsKey(p.$1) && p.$1 != n.id) p,
    ];
  }

  List<String> linked(NoteRef n) => [
    ..._links(n.properties['parents']),
    ..._links(n.properties['adoptive_parents']),
    ..._links(n.properties['spouse']),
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
  List<String> known(Object? raw) => _links(raw).where(seen.contains).toList();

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
  );
}
