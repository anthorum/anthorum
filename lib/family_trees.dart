/// The family trees of a vault: which one is up to date, drawing and saving
/// it. The page that shows one is `familyTreeRoute` (widgets/entity_header).
library;

import 'dart:async';
import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';

import 'package:anthorum_ui/diagnostics/app_log.dart';

/// What the Family tree button needs; a header without it has no button.
class FamilyTreeHost {
  const FamilyTreeHost({
    required this.storage,
    required this.index,
    this.deviceId = 'unknown',
    this.onOpenBoard,
    this.onOpenPath,
    this.onAddPicture,
    this.prefs,
    this.onPrefs,
  });
  final VaultStorage storage;
  final VaultIndex index;
  final String deviceId;

  /// Opens the saved board; the default pushes the whiteboard.
  final void Function(BuildContext context, Board board)? onOpenBoard;

  /// Opens the page of a person in the tree [board].
  final void Function(Board board, String path)? onOpenPath;

  /// Asks for a picture of the person and writes it on their page; gives its
  /// path, or null when there is none.
  final Future<String?> Function(NoteRef person)? onAddPicture;

  /// See [Whiteboard.prefs]; read when the board opens.
  final Map<String, String> Function()? prefs;
  final ValueChanged<Map<String, String>>? onPrefs;
}

/// What a family tree shows, whatever its cards' places: its people and the
/// lines between them. The pieces of a children's bar are left out, because
/// they depend on the order of the cards.
String _familyLinks(Board board) {
  bool onBar(String id) => id.contains(':bar');
  final parts = [
    for (final c in board.cards)
      if (c.type == 'person') c.id,
    for (final e in board.edges)
      if (!onBar(e.from) || !onBar(e.to))
        '${e.id} ${e.extra['style'] ?? ''} ${e.label}',
  ]..sort();
  return sha256.convert(utf8.encode(parts.join('\n'))).toString();
}

/// Changes with any card or line that the owner moves, adds or removes.
String _familyPlaces(Board board) {
  final parts = [
    for (final c in board.cards)
      c.type == 'point'
          ? c.id
          : '${c.id} ${c.x.round()} ${c.y.round()} ${c.w.round()} ${c.h.round()}',
  ]..sort();
  return sha256
      .convert(utf8.encode('${_familyLinks(board)}\n${parts.join('\n')}'))
      .toString();
}

/// Whether the owner put something on [board] that a new drawing would lose
/// and that [_familyPlaces] does not see: a frame, ink, a colour, a group, a
/// lock or a changed line.
bool _familyMarked(Board board) =>
    board.frames.isNotEmpty ||
    board.strokes.isNotEmpty ||
    board.cards.any(
      (c) =>
          c.color != null ||
          c.text != null ||
          c.group != null ||
          c.locked ||
          c.extra.isNotEmpty,
    ) ||
    board.edges.any(
      (e) => e.extra.keys.any((key) => key != 'head' && key != 'style'),
    );

/// The saved tree [id], or null when its file cannot be read: one damaged tree
/// must not keep the others from opening. The file itself is left alone.
Future<Board?> _readTree(VaultStorage storage, String id) async {
  try {
    return await readBoard(storage, id);
  } catch (error, stack) {
    unawaited(AppLog.instance?.record('family tree $id', error, stack));
    return null;
  }
}

/// The saved trees of [person], the most recently changed first.
Future<List<Board>> _savedFamilyTrees(
  VaultStorage storage,
  NoteRef person,
) async {
  if (!await storage.exists('boards')) return [];
  final name = RegExp(
    '^family-${RegExp.escape(person.id)}(?:-(\\d+))?\\.board\\.json\$',
  );
  final found = [
    for (final e in await storage.list(path: 'boards'))
      if (!e.isDirectory)
        if (name.firstMatch(e.path.split('/').last) case final match?)
          (
            id: e.path.split('/').last.replaceFirst('.board.json', ''),
            copy: int.tryParse(match.group(1) ?? '') ?? 1,
            modified: e.modified ?? DateTime(0),
          ),
  ];
  found.sort((a, b) {
    final byTime = b.modified.compareTo(a.modified);
    return byTime != 0 ? byTime : b.copy.compareTo(a.copy);
  });
  return [
    for (final f in found)
      // `family-ann-2` can also be the tree of a person with the id `ann-2`.
      if (await _readTree(storage, f.id) case final board?
          when board.scopeEntity == person.id)
        board,
  ];
}

/// The family tree of [person]: the person and every reachable relative, on a
/// board pinned to the person. Installs the family pack when missing (never
/// overwrites a changed one).
///
/// The saved tree opens again while the family is the same. Once the family
/// has changed, a tree that nobody rearranged is drawn again in place; a
/// rearranged one stays, and the new drawing is saved next to it. When a saved
/// tree holds more people than the new drawing, that tree is returned and
/// nothing is written.
Future<Board> createFamilyTreeBoard(FamilyTreeHost host, NoteRef person) async {
  final storage = host.storage;
  final pack = '$ontologyDir/family.json';
  if (!await storage.exists(pack)) {
    await storage.createDirectory(ontologyDir);
    await storage.writeText(pack, familyPackJson());
  } else if (isFamilyPackOld(await storage.readText(pack))) {
    // An untouched earlier pack gains the newer fields.
    await storage.writeText(pack, familyPackJson());
  }
  // Parents, adoptive parents, spouses and partners, until no new person
  // turns up.
  final family = familyOf(person.id, host.index.notes);
  final drawn = familyBoard(family.people, extras: family.extras);
  // A drawing that finds fewer people than a saved tree of this person is
  // missing data (0.38.4 lost every spouse written as a bare id): open the
  // saved tree instead of saving a worse one.
  int people(Board b) => b.cards.where((c) => c.type == 'person').length;
  final found = people(drawn);
  final saved = await _savedFamilyTrees(storage, person);
  Board? best;
  for (final board in saved) {
    if (best == null || people(board) > people(best)) best = board;
  }
  if (best != null && people(best) > found) return best;
  final links = _familyLinks(drawn);
  for (final board in saved) {
    // An older saved tree has no `familyLinks`: its own lines tell.
    if ((board.scopeExtra['familyLinks'] ?? _familyLinks(board)) == links) {
      return board;
    }
  }
  final untouched = saved
      .where(
        (b) =>
            b.scopeExtra['familyPlaces'] == _familyPlaces(b) &&
            !_familyMarked(b),
      )
      .firstOrNull;
  var id = untouched?.id ?? 'family-${person.id}';
  if (untouched == null) {
    for (var n = 2; await storage.exists(boardPath(id)); n++) {
      id = 'family-${person.id}-$n';
    }
  }
  final board = Board.fromJson({
    ...?untouched?.extra,
    ...drawn.toJson(),
    'id': id,
    'title': untouched?.title ?? '${person.title} family tree',
    'scope': {
      ...?untouched?.scopeExtra,
      ...drawn.scopeExtra,
      'entity': person.id,
      'familyLinks': links,
      'familyPlaces': _familyPlaces(drawn),
    },
  });
  await writeBoard(storage, board);
  return board;
}

/// The tree More > Family tree opens, so it is two taps from anywhere
/// (persona journey F-004): the tree of the person whose saved family tree
/// (`boards/family-*.board.json`) changed last, up to date as on their own
/// page ([createFamilyTreeBoard]). With none saved yet, it draws the tree of
/// the person with the most family links ([createFamilyTreeBoard] draws every
/// reachable relative, so any well-linked person gives the whole tree).
/// Returns null when the vault has no person with family links.
Future<Board?> openFamilyTreeBoard(FamilyTreeHost host) async {
  final storage = host.storage;
  if (await storage.exists('boards')) {
    final saved =
        [
          for (final e in await storage.list(path: 'boards'))
            if (!e.isDirectory &&
                e.path.split('/').last.startsWith('family-') &&
                e.path.endsWith('.board.json'))
              e,
        ]..sort(
          (a, b) =>
              (b.modified ?? DateTime(0)).compareTo(a.modified ?? DateTime(0)),
        );
    for (final e in saved) {
      final id = e.path
          .split('/')
          .last
          .replaceFirst(RegExp(r'\.board\.json$'), '');
      final board = await _readTree(storage, id);
      if (board == null) continue;
      final person = host.index.notes
          .where((n) => n.id == board.scopeEntity)
          .firstOrNull;
      return person == null ? board : createFamilyTreeBoard(host, person);
    }
  }
  // `[[id|Name]]` links, several to a value ("[[a]], [[b]]"), or bare ids and
  // names with commas between them ([familyFields]).
  int links(NoteRef n) {
    var count = 0;
    for (final f in familyFields) {
      final raw = n.properties[f];
      for (final item in raw is List ? raw : [?raw]) {
        final text = '$item';
        count += text.contains('[[')
            ? '[['.allMatches(text).length
            : text.split(',').where((part) => part.trim().isNotEmpty).length;
      }
    }
    return count;
  }

  final people = [
    for (final n in host.index.notes)
      if (n.kind == 'person') n,
  ];
  final linked = [
    for (final n in people)
      if (links(n) case final count when count > 0) (note: n, count: count),
  ]..sort((a, b) => b.count.compareTo(a.count));
  // Bare words may name nobody ("unknown"): the first one with a relative.
  for (final person in linked.take(20)) {
    if (familyOf(person.note.id, people).people.length > 1) {
      return createFamilyTreeBoard(host, person.note);
    }
  }
  return null;
}
