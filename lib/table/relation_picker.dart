import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'package:anthorum_ui/table/record_peek.dart' show PickRelation;
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/note_picker_sheet.dart';

/// The notes [column] may link to: notes whose kind is the column's range or a
/// subclass of it; when the column has no range, every note whose kind is not
/// structural ([structuralNoteKinds]). Notes already linked in [cell] (by id)
/// are left out, and so is the note at [exceptPath]. Sorted by title, ignoring case.
List<NoteRef> relationCandidates(
  Iterable<NoteRef> notes,
  Ontology ontology,
  TableColumn column,
  String cell, {
  String? exceptPath,

  /// Notes that live outside the vault (OpenLabTwin `olt:` entities). They
  /// follow exactly the same range rule as vault notes.
  Iterable<NoteRef> external = const [],
}) {
  final range = column.range;
  final linked = {for (final link in entityLinks(cell)) link.target};
  return [
    for (final note in [...notes, ...external])
      if (note.id.isNotEmpty &&
          !linked.contains(note.id) &&
          note.path != exceptPath &&
          (range == null
              ? !structuralNoteKinds.contains(note.kind)
              : ontology.isA(note.kind, range)))
        note,
  ]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
}

/// Lets the user pick one note for [column]: a bottom sheet, or a popover at
/// [anchor] when one is given and the screen is at least [kSidePeekMinWidth]
/// wide. The typed-text create row calls [create] and is hidden when
/// [allowCreate] is false. Returns the note, or null.
Future<NoteRef?> pickRelation(
  BuildContext context, {
  required TableColumn column,
  required List<NoteRef> candidates,
  Iterable<NoteRef> allNotes = const [],
  required Future<NoteRef?> Function(String title) create,
  Rect? anchor,
  bool allowCreate = true,
}) async {
  final known = <String, NoteRef>{};
  for (final note in [...allNotes, ...candidates]) {
    known.putIfAbsent(note.id, () => note);
    known.putIfAbsent(note.title.toLowerCase(), () => note);
    for (final alias in note.aliases) {
      known.putIfAbsent(alias.toLowerCase(), () => note);
    }
  }
  String subtitle(NoteRef note) {
    final parents = [
      for (final ref in note.partOf)
        if (known[ref] ?? known[ref.toLowerCase()] case final parent?)
          parent.title,
    ];
    return [
      if (note.kind.isNotEmpty)
        note.kind[0].toUpperCase() + note.kind.substring(1),
      if (parents.isNotEmpty) 'part of ${parents.join(', ')}',
    ].join(' · ');
  }

  String createLabel(String typed) => "Create '$typed'";
  final createSubtitle = column.range == null ? null : 'New ${column.range}';
  final wide = MediaQuery.sizeOf(context).width >= kSidePeekMinWidth;
  final chosen = anchor != null && wide
      ? await showNotePickerPopover(
          context,
          anchor: anchor,
          notes: candidates,
          heading: column.title,
          createLabelFor: allowCreate ? createLabel : null,
          createSubtitle: createSubtitle,
          subtitleFor: subtitle,
        )
      : await showAppSheet<Object>(
          context,
          isScrollControlled: true,
          // Lifts the sheet above the keyboard, as the record sheet does.
          builder: (sheet) => Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(sheet).bottom,
            ),
            child: NotePickerSheet(
              notes: candidates,
              heading: column.title,
              createLabelFor: allowCreate ? createLabel : null,
              createSubtitle: createSubtitle,
              showDismissHint: false,
              subtitleFor: subtitle,
            ),
          ),
        );
  if (chosen is NoteRef) return chosen;
  if (chosen is NotePickerCreate) return create(chosen.text);
  return null;
}

/// The picker for a database: offers [relationCandidates] of the field, and
/// its create row makes a note of the field's range with [createNote], unless
/// a note with that title already exists, which is then used. A field
/// without a range offers no create row.
PickRelation relationPickerFor({
  required Iterable<NoteRef> Function() notes,
  Iterable<NoteRef> Function()? external,
  required Ontology ontology,
  required Future<NoteRef?> Function(String title, String kind) createNote,
}) => (context, column, cell, {anchor, rowPath, allowCreate = true}) {
  final all = notes().toList();
  final range = column.range;
  return pickRelation(
    context,
    column: column,
    candidates: relationCandidates(
      all,
      ontology,
      column,
      cell,
      exceptPath: rowPath,
      external: external?.call() ?? const [],
    ),
    allNotes: all,
    anchor: anchor,
    allowCreate: allowCreate && range != null,
    create: (title) async {
      final existing = findExistingPage(all, title);
      if (existing != null && ontology.isA(existing.kind, range!)) {
        return existing;
      }
      return createNote(title, range!);
    },
  );
};
