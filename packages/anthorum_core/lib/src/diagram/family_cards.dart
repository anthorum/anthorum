import '../board.dart';
import 'family_layout.dart';
import 'family_notes.dart';
import 'family_view.dart';

/// What can be switched off on a tree's cards (not filters).
enum FamilyCardPart { dates, birthName, symbols }

/// [board] as a family tree shows and prints it: what the cards and lines say
/// beyond the drawing. Never saved, so a saved tree gets it too.
///
/// Person cards get `extra.lines` (birth line, dates), `extra.sex` (when
/// anyone in the tree has one) and `extra.adopted`. A couple's line gets
/// `extra.sign` (`married`, `divorced`, `partners`) with only the years
/// beside it; an adopted child's line gets `adopted 1993`.
Board familyDecorated(
  Board board,
  FamilyTreeData data, {
  Set<FamilyCardPart> parts = const {
    FamilyCardPart.dates,
    FamilyCardPart.birthName,
    FamilyCardPart.symbols,
  },
}) {
  final symbols = parts.contains(FamilyCardPart.symbols);
  Map<String, Object?> card(BoardCard c) {
    final id = c.ref;
    if (c.type != 'person' || id == null) return c.toJson();
    final born = familyYear(data.born[id]), died = familyYear(data.died[id]);
    final birth = parts.contains(FamilyCardPart.birthName)
        ? familyBirthLine(data.titles[id] ?? id, data.names[id] ?? const [])
        : '';
    final dates = parts.contains(FamilyCardPart.dates)
        ? [if (born != null) '* $born', if (died != null) '† $died'].join('  ')
        : '';
    return {
      ...c.toJson(),
      if (birth.isNotEmpty || dates.isNotEmpty)
        'lines': [if (birth.isNotEmpty) birth, if (dates.isNotEmpty) dates],
      if (symbols && data.sexes.isNotEmpty)
        'sex': (data.sexes[id] ?? FamilySex.unknown).name,
      if (symbols && (data.extras.adoptiveParents[id]?.isNotEmpty ?? false))
        'adopted': true,
    };
  }

  final unions = {
    for (final u in familyUnions(data.people, extras: data.extras))
      if (u.partners.length == 2) 'e:${u.id}': u,
  };
  Map<String, Object?> edge(BoardEdge e) {
    if (unions[e.id] case final u? when symbols) {
      final sign = switch (u.status) {
        'married' || 'widowed' => 'married',
        'divorced' || 'separated' => 'divorced',
        'partner' => 'partners',
        _ => null,
      };
      if (sign == null) return e.toJson();
      final from = familyYear(u.from), to = familyYear(u.to);
      // A lone year of death keeps its word: two rings alone say "married".
      final label = u.status == 'widowed' && from == null
          ? e.label
          : [?from, ?to].join('–');
      return {...e.toJson(), 'label': label, 'sign': sign};
    }
    final year = familyYear(data.adopted[e.to]);
    if (year != null &&
        e.extra['style'] == 'dashed' &&
        e.from.endsWith(':bar:${e.to}')) {
      return {...e.toJson(), 'label': 'adopted $year'};
    }
    return e.toJson();
  }

  return Board.fromJson({
    ...board.toJson(),
    'cards': [for (final c in board.cards) card(c)],
    'edges': [for (final e in board.edges) edge(e)],
  });
}
