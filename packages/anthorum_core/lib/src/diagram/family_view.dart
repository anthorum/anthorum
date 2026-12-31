import '../scanner.dart' show foldPageName;
import 'family_layout.dart';
import 'family_notes.dart';

// Views of a family tree: focus on one person (an hourglass), a relationship
// path between two people, and filters (side, surname, unsure, years). They
// work on [FamilyTreeData] and never change it.

/// Birth and adoptive parents of every person, kept to people in [data].
Map<String, List<String>> _parentsOf(FamilyTreeData data) {
  final ids = {for (final p in data.people) p.id};
  return {
    for (final p in data.people)
      p.id: {...p.parents, ...?data.extras.adoptiveParents[p.id]}.where((q) => q != p.id && ids.contains(q)).toList()
        ..sort(),
  };
}

Map<String, List<String>> _childrenOf(Map<String, List<String>> parents) {
  final children = {for (final id in parents.keys) id: <String>[]};
  for (final e in parents.entries) {
    for (final p in e.value) {
      children[p]!.add(e.key);
    }
  }
  for (final list in children.values) {
    list.sort();
  }
  return children;
}

/// Partners of every person: spouse, partnerships (also past ones) and the
/// other parent of a shared child, by birth or by adoption but not one of each.
Map<String, Set<String>> _partnersOf(FamilyTreeData data) {
  final ids = {for (final p in data.people) p.id};
  final partners = {for (final id in ids) id: <String>{}};
  void join(String a, String b) {
    if (a == b || !ids.contains(a) || !ids.contains(b)) return;
    partners[a]!.add(b);
    partners[b]!.add(a);
  }

  for (final p in data.people) {
    if (p.spouse case final s?) join(p.id, s);
  }
  for (final p in data.extras.partnerships) {
    join(p.a, p.b);
  }
  for (final p in data.people) {
    for (final set in [p.parents, data.extras.adoptiveParents[p.id] ?? const <String>[]]) {
      final list = set.where((q) => q != p.id).toList();
      for (var i = 0; i < list.length; i++) {
        for (var j = i + 1; j < list.length; j++) {
          join(list[i], list[j]);
        }
      }
    }
  }
  return partners;
}

/// People within [depth] steps of [start] along [next] (not [start] itself).
Set<String> _walk(String start, Map<String, List<String>> next, int depth) {
  final seen = <String>{};
  var level = [start];
  for (var d = 0; d < depth && level.isNotEmpty; d++) {
    level = [
      for (final id in level)
        for (final n in next[id] ?? const <String>[])
          if (n != start && seen.add(n)) n,
    ];
  }
  return seen;
}

/// [data] cut down to the people in [keep], links between them kept.
FamilyTreeData familySubset(FamilyTreeData data, Set<String> keep) => (
  people: [
    for (final p in data.people)
      if (keep.contains(p.id))
        (
          id: p.id,
          parents: p.parents.where(keep.contains).toList(),
          spouse: p.spouse != null && keep.contains(p.spouse) ? p.spouse : null,
        ),
  ],
  extras: FamilyExtras(
    partnerships: [
      for (final p in data.extras.partnerships)
        if (keep.contains(p.a) && keep.contains(p.b)) p,
    ],
    adoptiveParents: {
      for (final e in data.extras.adoptiveParents.entries)
        if (keep.contains(e.key))
          if (e.value.where(keep.contains).toList() case final list when list.isNotEmpty) e.key: list,
    },
  ),
  titles: {
    for (final e in data.titles.entries)
      if (keep.contains(e.key)) e.key: e.value,
  },
  born: {
    for (final e in data.born.entries)
      if (keep.contains(e.key)) e.key: e.value,
  },
  unsure: data.unsure.where(keep.contains).toSet(),
  names: {
    for (final e in data.names.entries)
      if (keep.contains(e.key)) e.key: e.value,
  },
  sexes: {
    for (final e in data.sexes.entries)
      if (keep.contains(e.key)) e.key: e.value,
  },
  died: {
    for (final e in data.died.entries)
      if (keep.contains(e.key)) e.key: e.value,
  },
  adopted: {
    // The date goes when no adoptive parent is left.
    for (final e in data.adopted.entries)
      if (keep.contains(e.key) && (data.extras.adoptiveParents[e.key]?.any(keep.contains) ?? false)) e.key: e.value,
  },
);

/// The people of an hourglass around [focus]: [focus], their ancestors up to
/// [up] generations, their descendants down to [down] generations, and the
/// partners of [focus] and of each descendant (so every child shows both
/// parents). Siblings, aunts and cousins are left out, as in the hourglass
/// charts of Gramps and webtrees; re-centre on someone to see theirs.
Set<String> familyHourglassIds(FamilyTreeData data, String focus, {int up = 3, int down = 2}) {
  final parents = _parentsOf(data);
  if (!parents.containsKey(focus)) return {};
  final children = _childrenOf(parents);
  final partners = _partnersOf(data);
  final ancestors = _walk(focus, parents, up < 0 ? 0 : up);
  final descendants = _walk(focus, children, down < 0 ? 0 : down);
  return {
    focus,
    ...ancestors,
    ...descendants,
    for (final id in [focus, ...descendants]) ...partners[id]!,
  };
}

/// [data] cut down to [familyHourglassIds].
FamilyTreeData familyHourglass(FamilyTreeData data, String focus, {int up = 3, int down = 2}) =>
    familySubset(data, familyHourglassIds(data, focus, up: up, down: down));

/// How far an hourglass around [focus] could reach: the number of ancestor
/// and descendant generations in [data] (for the steppers' upper bounds).
({int up, int down}) familyDepths(FamilyTreeData data, String focus) {
  final parents = _parentsOf(data);
  if (!parents.containsKey(focus)) return (up: 0, down: 0);
  final children = _childrenOf(parents);
  int depth(Map<String, List<String>> next) {
    var d = 0;
    final seen = {focus};
    var level = [focus];
    while (true) {
      level = [
        for (final id in level)
          for (final n in next[id]!)
            if (seen.add(n)) n,
      ];
      if (level.isEmpty) return d;
      d++;
    }
  }

  return (up: depth(parents), down: depth(children));
}

/// One step of a relationship path: the person reached and how
/// ([relation] is `parent`, `child` or `partner` of the step before).
typedef FamilyStep = ({String id, String relation});

/// The shortest chain of parent, child and partner links from [from] to
/// [to], not counting [from]; empty when they are not related (or the same).
/// Blood links win a tie over partner links, then ids in order.
List<FamilyStep> familyPath(FamilyTreeData data, String from, String to) {
  final parents = _parentsOf(data);
  if (from == to || !parents.containsKey(from) || !parents.containsKey(to)) return const [];
  final children = _childrenOf(parents);
  final partners = _partnersOf(data);
  final back = <String, FamilyStep>{};
  final seen = {from};
  var level = [from];
  while (level.isNotEmpty && !seen.contains(to)) {
    final next = <String>[];
    for (final id in level) {
      for (final (relation, ids) in [
        ('parent', parents[id]!),
        ('child', children[id]!),
        ('partner', partners[id]!.toList()..sort()),
      ]) {
        for (final n in ids) {
          if (seen.add(n)) {
            back[n] = (id: id, relation: relation);
            next.add(n);
          }
        }
      }
    }
    level = next;
  }
  if (!seen.contains(to)) return const [];
  final steps = <FamilyStep>[];
  for (var at = to; at != from; at = back[at]!.id) {
    steps.add((id: at, relation: back[at]!.relation));
  }
  return steps.reversed.toList();
}

/// How [a] and [b] are brother or sister to each other.
enum FamilySibling { full, half, adoptive, step }

/// Whether [a] and [b] share parents, from what is written: both birth
/// parents (full), one of two known ones (half), a parent by adoption, or no
/// one while a parent of [a] and a parent of [b] are partners (step). Null for
/// anything else, and when a missing parent leaves full or half open.
FamilySibling? familySibling(FamilyTreeData data, String a, String b) {
  if (a == b) return null;
  Set<String> birth(String id) => {...?data.people.where((p) => p.id == id).firstOrNull?.parents};
  Set<String> adoptive(String id) => {...?data.extras.adoptiveParents[id]};
  final pa = birth(a), pb = birth(b);
  final shared = pa.intersection(pb);
  if (shared.length >= 2) return FamilySibling.full;
  if (shared.length == 1) return pa.length >= 2 && pb.length >= 2 ? FamilySibling.half : null;
  final allA = {...pa, ...adoptive(a)}, allB = {...pb, ...adoptive(b)};
  if (allA.intersection(allB).isNotEmpty) return FamilySibling.adoptive;
  final partners = _partnersOf(data);
  return allA.any((p) => partners[p]?.any(allB.contains) ?? false) ? FamilySibling.step : null;
}

/// `Half-brother`, `Step-sister`, or `Half-sibling` without a known [sex].
String familySiblingName(FamilySibling kind, FamilySex? sex) {
  final word = switch (sex) {
    FamilySex.male => 'brother',
    FamilySex.female => 'sister',
    _ => 'sibling',
  };
  return switch (kind) {
    FamilySibling.full => '${word[0].toUpperCase()}${word.substring(1)}',
    FamilySibling.half => 'Half-$word',
    FamilySibling.adoptive => 'Adoptive $word',
    FamilySibling.step => 'Step-$word',
  };
}

/// The sides of [focus]'s family, one per known parent (birth parents first,
/// then adoptive): that parent, their ancestors, everyone descended from
/// those ancestors, and the partners of all of them. Keyed by the parent's
/// id; [focus] and their siblings belong to every side.
Map<String, Set<String>> familySides(FamilyTreeData data, String focus) {
  final parents = _parentsOf(data);
  if (!parents.containsKey(focus)) return {};
  final children = _childrenOf(parents);
  final partners = _partnersOf(data);
  final person = data.people.firstWhere((p) => p.id == focus);
  final order = [
    ...person.parents.where(parents.containsKey),
    ...?data.extras.adoptiveParents[focus]?.where(parents.containsKey),
  ];
  const all = 1 << 30;
  return {
    for (final parent in order.toSet())
      parent: () {
        final top = {parent, ..._walk(parent, parents, all)};
        final blood = {...top, for (final a in top) ..._walk(a, children, all)};
        return {...blood, for (final b in blood) ...partners[b]!};
      }(),
  };
}

const _latin = {
  'а': 'a', 'б': 'b', 'в': 'v', 'г': 'g', 'д': 'd', 'е': 'e', 'ж': 'zh', 'з': 'z', 'и': 'i', 'к': 'k', //
  'л': 'l', 'м': 'm', 'н': 'n', 'о': 'o', 'п': 'p', 'р': 'r', 'с': 's', 'т': 't', 'у': 'u', 'ф': 'f', //
  'х': 'kh', 'ц': 'ts', 'ч': 'ch', 'ш': 'sh', 'щ': 'shch', 'ъ': '', 'ы': 'i', 'ь': '', 'э': 'e', //
  'ю': 'iu', 'я': 'ia', 'і': 'i', 'є': 'ie', 'ґ': 'g',
};

/// A surname reduced to its shared stem, for comparing only:
/// - one name in Cyrillic and in Latin letters, by any of the usual rules
///   (passports wrote я as `ya` and later as `ia`): `Беляк`, `Belyak`,
///   `Beliak`;
/// - male and female forms: `Ivanova` and `Ivanov`, `Dainovskaya` and
///   `Dainovskiy`.
///
/// Case and accents are ignored.
String familySurnameKey(String word) {
  final folded = foldPageName(word.replaceAll(RegExp(r"[()\[\],.'’ʹ]"), '')).trim();
  // A soft sign before a vowel is heard, and mostly written, as an i.
  final heard = folded.replaceAll(RegExp('ь(?=[аеиоуэюя])'), 'и');
  final w = [for (final c in heard.split('')) _latin[c] ?? c].join()
      .replaceAll(RegExp('[yj]'), 'i')
      .replaceAll('w', 'v')
      .replaceAll('tz', 'ts')
      .replaceAll('x', 'ks')
      .replaceAll(RegExp('i{2,}'), 'i');
  for (final end in const ['skaia', 'ski']) {
    if (w.length > end.length + 2 && w.endsWith(end)) return '${w.substring(0, w.length - end.length)}sk';
  }
  for (final end in const ['ova', 'eva', 'ina']) {
    if (w.length > end.length + 2 && w.endsWith(end)) return w.substring(0, w.length - 1);
  }
  return w;
}

List<String> _nameWords(String title) {
  final all = [
    for (final w in title.trim().split(RegExp(r'\s+')))
      if (w.replaceAll(RegExp(r'[()\[\],.]'), '') case final word when word.length >= 2) word,
  ];
  // "Anna's grandmother": a possessive or a lower-case word is not a name.
  bool name(String w) {
    final bare = w.replaceAll(RegExp(r'[()\[\],.]'), '');
    return !RegExp(r"['’]s$").hasMatch(bare) &&
        bare[0] != bare[0].toLowerCase() &&
        !_kinWords.contains(foldPageName(bare));
  }

  return all.where(name).toList();
}

/// Words for a relative, which titles such as "Мама" or "Grandma Ann" carry.
final _kinWords = {
  for (final word
      in ('муж жена мама папа мать отец сын дочь дочка брат сестра бабушка дедушка '
              'баба дед тётя дядя внук внучка племянник племянница свекровь свёкор '
              'тёща тесть зять невестка сноха прабабушка прадедушка прадед отчим '
              'мачеха husband wife mother father mom mum dad son daughter brother '
              'sister grandmother grandfather grandma grandpa granny aunt uncle '
              'cousin nephew niece grandson granddaughter stepmother stepfather')
          .split(' '))
    foldPageName(word),
};

/// Endings that mark a word as a surname when nothing else decides.
const _surnameEndings = [
  'ov',
  'ev',
  'ova',
  'eva',
  'sky',
  'skiy',
  'skaya',
  'enko',
  'yan',
  'son',
  'sen',
  'ов',
  'ев',
  'ова',
  'ева',
  'ский',
  'ская',
  'цкий',
  'цкая',
  'енко',
  'ян',
];

/// Each person's surname as written in their title. Names come in either
/// order ("Smith John", "John Smith", "Остап Воронцов"), so the word is
/// one with a surname ending (a mother and daughter can share a first name,
/// so a shared word alone is not enough); else the one shared with a parent
/// or child; else the one shared with most people in the tree; else the
/// first word. Possessives, lower-case words ("Anna's grandmother") and words
/// for a relative are not names. A title with one name only gives a first
/// name, unless it has a surname ending or is another person's surname. People
/// whose title has no surname are left out.
Map<String, String> familySurnameWords(FamilyTreeData data) {
  final words = {for (final e in data.titles.entries) e.key: _nameWords(e.value)};
  final people = <String, Set<String>>{};
  for (final e in words.entries) {
    for (final w in e.value) {
      people.putIfAbsent(familySurnameKey(w), () => {}).add(e.key);
    }
    // A daughter's birth name tells which word is her parents' surname.
    for (final name in data.names[e.key] ?? const <FamilyName>[]) {
      for (final w in _nameWords(name.name)) {
        people.putIfAbsent(familySurnameKey(w), () => {}).add(e.key);
      }
    }
  }
  final relatives = <String, Set<String>>{};
  for (final p in data.people) {
    for (final parent in p.parents) {
      if (parent == p.id) continue;
      relatives.putIfAbsent(p.id, () => {}).add(parent);
      relatives.putIfAbsent(parent, () => {}).add(p.id);
    }
  }
  bool ending(String w) {
    final f = foldPageName(w.replaceAll(RegExp(r'[()\[\],.]'), '')).trim();
    return _surnameEndings.any((e) => f.length > e.length + 1 && f.endsWith(foldPageName(e)));
  }

  final out = <String, String>{};
  for (final e in words.entries) {
    final list = e.value;
    if (list.isEmpty) continue;
    final family = relatives[e.key] ?? const <String>{};
    (int, int, int, int) score(int i) {
      final sharing = people[familySurnameKey(list[i])] ?? const <String>{};
      return (
        ending(list[i]) ? 1 : 0,
        sharing.any(family.contains) ? 1 : 0,
        sharing.length >= 2 ? sharing.length : 0,
        -i,
      );
    }

    var best = 0;
    for (var i = 1; i < list.length; i++) {
      final a = score(i), b = score(best);
      if (a.$1 != b.$1
          ? a.$1 > b.$1
          : a.$2 != b.$2
          ? a.$2 > b.$2
          : a.$3 != b.$3
          ? a.$3 > b.$3
          : a.$4 > b.$4) {
        best = i;
      }
    }
    out[e.key] = list[best].replaceAll(RegExp(r'[()\[\],.]'), '');
  }
  final known = {
    for (final e in out.entries)
      if (words[e.key]!.length > 1) familySurnameKey(e.value),
  };
  out.removeWhere(
    (id, word) =>
        words[id]!.length == 1 &&
        !ending(word) &&
        !known.contains(familySurnameKey(word)),
  );
  return out;
}

/// Surname chips for a tree: each person's surname ([familySurnameWords]) and
/// the ones they had before ([FamilyTreeData.names]), by [familySurnameKey],
/// with how many people share it. Only surnames of
/// two or more people; most common first, then by name. The label is the
/// form that occurs most often.
List<({String key, String label, int count})> familySurnames(FamilyTreeData data) {
  final forms = <String, Map<String, int>>{};
  final now = familySurnameWords(data);
  final keys = {for (final word in now.values) familySurnameKey(word)};
  for (final p in data.people) {
    // One form for each surname of a person: the one in the title first.
    final own = <String, String>{};
    final word = now[p.id];
    if (word != null) own[familySurnameKey(word)] = word;
    for (final name in data.names[p.id] ?? const <FamilyName>[]) {
      final words = _nameWords(name.name);
      if (words.length < 2) continue;
      // Written first or last: the word that is a surname in this tree.
      final word = words.where((w) => keys.contains(familySurnameKey(w))).firstOrNull;
      if (word != null) own.putIfAbsent(familySurnameKey(word), () => word);
    }
    for (final e in own.entries) {
      final m = forms.putIfAbsent(e.key, () => {});
      m[e.value] = (m[e.value] ?? 0) + 1;
    }
  }
  final out = [
    for (final e in forms.entries)
      if (e.value.values.fold(0, (a, b) => a + b) case final count when count >= 2)
        (
          key: e.key,
          label:
              (e.value.entries.toList()
                    ..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key)))
                  .first
                  .key,
          count: count,
        ),
  ];
  out.sort((a, b) => b.count != a.count ? b.count.compareTo(a.count) : a.label.compareTo(b.label));
  return out;
}

/// The year of a written date (`1923`, `1923-05-01`, `c. 1923`), or null.
int? familyYear(String? date) => date == null ? null : int.tryParse(RegExp(r'\b(\d{4})\b').firstMatch(date)?[1] ?? '');

/// Birth years of the people in [data] that have one.
Map<String, int> familyBornYears(FamilyTreeData data) => {
  for (final e in data.born.entries) e.key: ?familyYear(e.value),
};

/// What a family tree shows at full strength; everyone else is faded in
/// place. Every part that is set must match.
class FamilyFilter {
  const FamilyFilter({this.side, this.surname, this.showUnsure = true, this.fromYear, this.toYear});

  /// A parent id from [familySides] of the focus person.
  final String? side;

  /// A key from [familySurnames]; matches any word of a title (so a maiden
  /// name in brackets counts) or of the person's other names.
  final String? surname;

  /// Whether people tagged [familyUnsureTag] stay at full strength.
  final bool showUnsure;

  /// Birth year window, inclusive. People without a birth year are kept.
  final int? fromYear, toYear;

  bool get isEmpty => side == null && surname == null && showUnsure && fromYear == null && toYear == null;

  FamilyFilter copyWith({
    String? Function()? side,
    String? Function()? surname,
    bool? showUnsure,
    int? Function()? fromYear,
    int? Function()? toYear,
  }) => FamilyFilter(
    side: side == null ? this.side : side(),
    surname: surname == null ? this.surname : surname(),
    showUnsure: showUnsure ?? this.showUnsure,
    fromYear: fromYear == null ? this.fromYear : fromYear(),
    toYear: toYear == null ? this.toYear : toYear(),
  );

  @override
  bool operator ==(Object other) =>
      other is FamilyFilter &&
      other.side == side &&
      other.surname == surname &&
      other.showUnsure == showUnsure &&
      other.fromYear == fromYear &&
      other.toYear == toYear;

  @override
  int get hashCode => Object.hash(side, surname, showUnsure, fromYear, toYear);
}

/// The people of [data] that [filter] fades (does not match). [focus] is
/// the person whose sides [FamilyFilter.side] names.
Set<String> familyFaded(FamilyTreeData data, String focus, FamilyFilter filter) {
  if (filter.isEmpty) return {};
  final side = filter.side == null ? null : familySides(data, focus)[filter.side];
  final years = familyBornYears(data);
  bool matches(String id) {
    if (side != null && !side.contains(id)) return false;
    if (filter.surname case final key?) {
      final words = [
        data.titles[id] ?? id,
        for (final n in data.names[id] ?? const <FamilyName>[]) n.name,
      ].expand((n) => n.split(RegExp(r'\s+')));
      if (!words.any((w) => w.isNotEmpty && familySurnameKey(w) == key)) return false;
    }
    if (!filter.showUnsure && data.unsure.contains(id)) return false;
    if (years[id] case final y?) {
      if (filter.fromYear case final f? when y < f) return false;
      if (filter.toYear case final t? when y > t) return false;
    }
    return true;
  }

  return {
    for (final p in data.people)
      if (!matches(p.id)) p.id,
  };
}
