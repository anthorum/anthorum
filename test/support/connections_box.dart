import 'package:anthorum_core/models.dart';

/// A made-up trip: a plan that links to a boat, which links to the harbour;
/// a packing list on the same tag as the plan; and a page on its own.
VaultIndex connectionsBox() {
  NoteRef page(
    String id,
    String title, {
    String kind = 'note',
    List<String> tags = const [],
    DateTime? changed,
  }) => NoteRef(
    id: id,
    path: 'notes/$id.typ',
    title: title,
    kind: kind,
    outgoingLinks: const [],
    tags: tags,
    modifiedMillis: changed?.millisecondsSinceEpoch,
  );
  final pages = [
    page('plan', 'Trip plan', tags: ['trip'], changed: DateTime(2026, 12, 20)),
    page('boat', 'Boat', changed: DateTime(2026, 12, 18)),
    page('harbour', 'Harbour', changed: DateTime(2026, 12, 12)),
    page(
      'packing',
      'Packing list',
      tags: ['trip'],
      changed: DateTime(2026, 12, 3),
    ),
    page('recipe', 'Soup'),
  ];
  return VaultIndex(
    notesByPath: {for (final p in pages) p.path: p},
    backlinksByTarget: const {
      'notes/boat.typ': ['notes/plan.typ'],
      'notes/harbour.typ': ['notes/boat.typ'],
    },
    tasks: const [
      TaskRef(id: 't1', notePath: 'notes/harbour.typ', text: 'Book a place'),
      TaskRef(id: 't2', notePath: 'notes/harbour.typ', text: 'Ask the price'),
      TaskRef(
        id: 't3',
        notePath: 'notes/harbour.typ',
        text: 'Find the address',
        status: 'done',
      ),
      TaskRef(id: 't4', notePath: 'notes/packing.typ', text: 'Buy a rope'),
    ],
  );
}
