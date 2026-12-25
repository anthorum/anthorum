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

  /// Every name a person has had ([familyNames]), for people who have some.
  Map<String, List<FamilyName>> names,

  /// `sex`, for people whose page has the field.
  Map<String, FamilySex> sexes,

  /// Death date as written (`died`), for people who have one.
  Map<String, String> died,

  /// Adoption date as written on an `adoptive_parents` item.
  Map<String, String> adopted,
});

/// Why a person has a name. [spelling] is the same name in other letters or
/// by other transliteration rules (`"Diana Belyak, spelled 2005"`), as papers
/// write it: not another name, so no line or bar changes for it.
enum FamilyNameKind { birth, married, adopted, changed, spelling, aka }

/// Whether [kind] is a name the person went by, one after another.
bool familyNameInUse(FamilyNameKind kind) => kind != FamilyNameKind.spelling && kind != FamilyNameKind.aka;

typedef FamilyName = ({String name, FamilyNameKind kind, String? from});

enum FamilySex { male, female, unknown }

FamilySex familySex(Object? raw) => switch ('${(raw is List ? raw.firstOrNull : raw) ?? ''}'.trim().toLowerCase()) {
  'male' || 'm' || 'man' => FamilySex.male,
  'female' || 'f' || 'woman' => FamilySex.female,
  _ => FamilySex.unknown,
};

FamilyNameKind? _nameKind(String words) {
  final w = words.toLowerCase();
  if (RegExp(r'\balso known as\b|\baka\b').hasMatch(w)) return FamilyNameKind.aka;
  if (RegExp(r'\b(born|birth|nee)\b|\bnée(\s|$)').hasMatch(w)) return FamilyNameKind.birth;
  if (RegExp(r'\bspel(led|t|ling)\b').hasMatch(w)) return FamilyNameKind.spelling;
  if (w.contains('married')) return FamilyNameKind.married;
  if (w.contains('adopted')) return FamilyNameKind.adopted;
  if (w.contains('changed')) return FamilyNameKind.changed;
  return null;
}

/// One `names` item: `"Nora Moss, married 1980"` or `(name:, kind:, from:)`.
FamilyName? _familyName(Object? item) {
  if (item is Map) {
    final name = '${item['name'] ?? ''}'.trim();
    if (name.isEmpty) return null;
    final from = '${item['from'] ?? ''}'.trim();
    return (
      name: name,
      kind: _nameKind('${item['kind'] ?? ''}') ?? FamilyNameKind.aka,
      from: from.isEmpty ? null : from,
    );
  }
  final s = '${item ?? ''}'.trim();
  final comma = s.lastIndexOf(',');
  final tail = comma < 0 ? '' : s.substring(comma + 1);
  final kind = _nameKind(tail);
  final from = _year.firstMatch(tail)?[0];
  // A comma that gives no reason and no date belongs to the name.
  final name = kind == null && from == null ? s : s.substring(0, comma).trim();
  if (name.isEmpty) return null;
  return (name: name, kind: kind ?? (from == null ? FamilyNameKind.aka : FamilyNameKind.changed), from: from);
}

/// The names in `names`, in time order: birth first, then spellings and `aka`
/// last, and names
/// without a date stay where they were written.
List<FamilyName> familyNames(Object? raw) {
  final all = [for (final item in raw is List ? raw : [?raw]) ?_familyName(item)];
  List<FamilyName> of(bool Function(FamilyNameKind) test) => [
    for (final n in all)
      if (test(n.kind)) n,
  ];
  final used = of((k) => k != FamilyNameKind.birth && familyNameInUse(k));
  // Sort the dated names among their own places; the index keeps ties stable.
  // The date in the text is compared, not the words around it ("c. 1980").
  String? date(FamilyName n) => _year.firstMatch(n.from ?? '')?[0];
  final dated = [
    for (var i = 0; i < used.length; i++)
      if (date(used[i]) case final d?) (i, d, used[i]),
  ]..sort((a, b) => a.$2.compareTo(b.$2) != 0 ? a.$2.compareTo(b.$2) : a.$1 - b.$1);
  var next = 0;
  return [
    ...of((k) => k == FamilyNameKind.birth),
    for (final n in used) date(n) == null ? n : dated[next++].$3,
    ...of((k) => k == FamilyNameKind.spelling),
    ...of((k) => k == FamilyNameKind.aka),
  ];
}

/// The line under a card's title: `born Lind, then Moss`, with the whole name
/// where more than the surname (the last word) differs from [title]. Empty
/// without a birth name, or when it is the title. Spellings and `aka` names
/// are left out.
String familyBirthLine(String title, List<FamilyName> names) {
  List<String> words(String s) => s.trim().split(RegExp(r'\s+'));
  String given(String s) {
    final w = words(s);
    return foldPageName(w.take(w.length - 1).join(' '));
  }

  String short(String name) => given(name) == given(title) ? words(name).last : name;
  final birth = names.where((n) => n.kind == FamilyNameKind.birth).firstOrNull;
  if (birth == null || foldPageName(birth.name) == foldPageName(title)) return '';
  final seen = {foldPageName(short(title)), foldPageName(short(birth.name))};
  final then = [
    for (final n in names)
      if (n.kind != FamilyNameKind.birth && familyNameInUse(n.kind) && foldPageName(n.name) != foldPageName(title))
        if (seen.add(foldPageName(short(n.name)))) short(n.name),
  ];
  return ['born ${short(birth.name)}', for (final n in then) 'then $n'].join(', ');
}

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
  final adopted = <String, String>{};
  for (final id in ids) {
    final n = byId[id]!;
    final a = known(n.properties['adoptive_parents']);
    if (a.isNotEmpty) adoptive[id] = a;
    final raw = n.properties['adoptive_parents'];
    for (final item in raw is List ? raw : [?raw]) {
      // The date stands outside the link; a title may hold a year too.
      final date = _year.firstMatch('$item'.replaceAll(RegExp(r'\[\[[^\]]*\]\]'), ' '))?[0];
      if (date != null && '$item'.contains('[[') && known(item).isNotEmpty) adopted[id] ??= date;
    }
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
  Map<String, String> written(String key) => {
    for (final id in ids)
      if ('${byId[id]!.properties[key] ?? ''}'.trim() case final v when v.isNotEmpty) id: v,
  };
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
    born: written('born'),
    unsure: {for (final id in ids) if (byId[id]!.tags.contains(familyUnsureTag)) id},
    names: {
      for (final id in ids)
        if (familyNames(byId[id]!.properties['names']) case final list when list.isNotEmpty) id: list,
    },
    sexes: {for (final id in written('sex').keys) id: familySex(byId[id]!.properties['sex'])},
    died: written('died'),
    adopted: adopted,
  );
}
