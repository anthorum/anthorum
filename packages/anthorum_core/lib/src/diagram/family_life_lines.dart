import '../scanner.dart' show foldPageName;
import 'family_layout.dart';
import 'family_notes.dart';
import 'family_view.dart';

// Life lines: a family tree as one bar per person on a time axis.

/// A stretch of a life under one name, in years. [surname] is its
/// [familySurnameKey], empty when the name has none.
typedef FamilyLifeSegment = ({String name, String surname, int from, int to});

/// One person's bar. [startGuess] and [endGuess] mark a year that no page
/// gives; the bar of someone who may still be alive simply ends today.
typedef FamilyLifeRow = ({
  String id,
  int start,
  int end,
  bool startGuess,
  bool endGuess,
  List<FamilyLifeSegment> segments,
});

enum FamilyLifeLinkKind { marriage, divorce, birth, adoption }

/// A dated link between two rows: the partners of a marriage or divorce, or
/// the parent ([from]) and child ([to]) of a birth or adoption.
typedef FamilyLifeLink = ({FamilyLifeLinkKind kind, String from, String to, int year});

typedef FamilyLifeLines = ({List<FamilyLifeRow> rows, List<FamilyLifeLink> links});

/// The longest life guessed when no death year is written.
const _guessedAge = 90;

/// The rows of [data] in family order (a couple next to each other, their
/// children under them, each person once) and their dated links. [today] is
/// the current year.
FamilyLifeLines familyLifeLines(FamilyTreeData data, {required int today}) {
  final born = familyBornYears(data);
  final guesses = familyYearGuesses(data.people, extras: data.extras, bornYears: born);
  // Without any year the guesses count from 0: put the youngest 25 years ago.
  final shift = born.isEmpty && guesses.isNotEmpty
      ? today - 25 - guesses.values.reduce((a, b) => a > b ? a : b)
      : 0;
  final surnames = familySurnameWords(data);

  FamilyLifeRow row(String id) {
    final died = familyYear(data.died[id]);
    var start = born[id] ?? (guesses[id]! + shift).round();
    // A guess cannot be after the death, or after today.
    if (born[id] == null) {
      if (died != null && start >= died) start = died - 25;
      if (start > today) start = today;
    }
    var end = died ?? (start + _guessedAge < today ? start + _guessedAge : today);
    if (end < start) end = start;
    return (
      id: id,
      start: start,
      end: end,
      startGuess: born[id] == null,
      // Without a death year someone young enough is alive: no guess.
      endGuess: died == null && end < today,
      segments: _segments(data.titles[id] ?? id, data.names[id] ?? const [], surnames[id], start, end),
    );
  }

  final unions = familyUnions(data.people, extras: data.extras);
  final rows = {for (final p in data.people) p.id: row(p.id)};
  return (rows: [for (final id in _familyOrder(data, unions, rows)) rows[id]!], links: _links(data, unions, born));
}

List<FamilyLifeSegment> _segments(String title, List<FamilyName> names, String? surname, int start, int end) {
  List<String> words(String s) => s.trim().split(RegExp(r'\s+'));
  // A surname stands first or last, as it does in the title.
  final first =
      surname != null && words(title).length > 1 && foldPageName(words(title).first) == foldPageName(surname);
  String key(String name) {
    if (surname == null) return '';
    final w = words(name);
    return familySurnameKey(first ? w.first : w.last);
  }

  final changes = [
    for (final n in names)
      if (n.kind != FamilyNameKind.birth && familyNameInUse(n.kind))
        if (familyYear(n.from) case final year?) (year: year, name: n.name),
  ];
  var name = changes.isEmpty
      ? title
      : names.where((n) => n.kind == FamilyNameKind.birth).firstOrNull?.name ?? title;
  var from = start;
  final out = <FamilyLifeSegment>[];
  for (final change in changes) {
    // Never back: names given out of order must not overlap.
    final year = change.year.clamp(from, end);
    if (year > from) out.add((name: name, surname: key(name), from: from, to: year));
    name = change.name;
    from = year;
  }
  if (end > from || out.isEmpty) out.add((name: name, surname: key(name), from: from, to: end));
  return out;
}

/// Depth first from the couples without parents, oldest generation first.
List<String> _familyOrder(FamilyTreeData data, List<FamilyUnion> unions, Map<String, FamilyLifeRow> rows) {
  final generation = familyGenerations(data.people, extras: data.extras);
  int byAge(String a, String b) {
    final c = rows[a]!.start.compareTo(rows[b]!.start);
    return c != 0 ? c : a.compareTo(b);
  }

  final partners = {for (final id in rows.keys) id: <String>{}};
  final children = {for (final id in rows.keys) id: <String>{}};
  final hasParents = <String>{};
  // Earlier partnerships first.
  final dated = [...unions]
    ..sort((a, b) {
      final c = (familyYear(a.from) ?? 9999).compareTo(familyYear(b.from) ?? 9999);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
  for (final u in dated) {
    for (final a in u.partners) {
      partners[a]!.addAll(u.partners.where((b) => b != a));
      children[a]!.addAll([...u.children, ...u.adopted]);
    }
    hasParents.addAll([...u.children, ...u.adopted]);
  }

  /// The people joined to [id] by partnerships, each next to a partner.
  List<String> couple(String id) {
    final all = <String>{id};
    final todo = [id];
    while (todo.isNotEmpty) {
      for (final n in partners[todo.removeLast()]!) {
        if (all.add(n)) todo.add(n);
      }
    }
    // Walk from an end of the chain, [id] itself when it is one.
    final start = partners[id]!.length <= 1
        ? id
        : all.firstWhere((m) => partners[m]!.length <= 1, orElse: () => id);
    final out = <String>[];
    final seen = <String>{};
    void walk(String m) {
      if (!seen.add(m)) return;
      out.add(m);
      partners[m]!.forEach(walk);
    }

    walk(start);
    return out;
  }

  final order = <String>{};
  void visit(String id) {
    if (order.contains(id)) return;
    final block = [
      for (final m in couple(id))
        if (!order.contains(m)) m,
    ];
    order.addAll(block);
    ({for (final m in block) ...children[m]!}.toList()..sort(byAge)).forEach(visit);
  }

  final ids = rows.keys.toList()
    ..sort((a, b) {
      final c = generation[a]!.compareTo(generation[b]!);
      return c != 0 ? c : byAge(a, b);
    });
  for (final id in ids) {
    if (!couple(id).any(hasParents.contains)) visit(id);
  }
  ids.forEach(visit);
  return order.toList();
}

/// Links without a year are left out.
List<FamilyLifeLink> _links(FamilyTreeData data, List<FamilyUnion> unions, Map<String, int> born) {
  final out = <FamilyLifeLink>[];
  void add(FamilyLifeLinkKind kind, String from, String to, int? year) {
    if (year != null && from != to) out.add((kind: kind, from: from, to: to, year: year));
  }

  for (final u in unions) {
    if (u.partners.length != 2) continue;
    final a = u.partners.first, b = u.partners.last;
    // As on the tree, a dated partnership without a status is a marriage.
    if (u.status != 'partner') add(FamilyLifeLinkKind.marriage, a, b, familyYear(u.from));
    if (u.status == 'divorced' || u.status == 'separated') {
      add(FamilyLifeLinkKind.divorce, a, b, familyYear(u.to));
    }
  }
  final ids = {for (final p in data.people) p.id};
  for (final p in data.people) {
    for (final parent in p.parents.toSet().where(ids.contains)) {
      add(FamilyLifeLinkKind.birth, parent, p.id, born[p.id]);
    }
    for (final parent in (data.extras.adoptiveParents[p.id] ?? const <String>[]).toSet().where(ids.contains)) {
      add(FamilyLifeLinkKind.adoption, parent, p.id, familyYear(data.adopted[p.id]));
    }
  }
  return out;
}
