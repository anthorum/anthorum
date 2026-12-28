// Surface: libraryArticles
import 'dart:async';

import 'package:anthorum_core/table.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/table/content_list.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'property_select_chip.dart';

/// The notes of [kind], newest first; notes of the same time keep their order.
List<NoteRef> notesOfKind(List<NoteRef> notes, String kind) {
  final found = [
    for (final note in notes)
      if (note.kind == kind) note,
  ];
  final order = List.generate(found.length, (i) => i)
    ..sort((a, b) {
      final byTime = (found[b].modifiedMillis ?? 0).compareTo(
        found[a].modifiedMillis ?? 0,
      );
      return byTime == 0 ? a.compareTo(b) : byTime;
    });
  return [for (final i in order) found[i]];
}

/// The values in use, for a column whose choices come from the items.
List<String> usedValues(Iterable<String> values) =>
    {...values.where((value) => value.isNotEmpty)}.toList()..sort();

/// A column the table shows but does not change.
ContentField<NoteRef> readField(
  String name,
  String label,
  String Function(NoteRef note) read, {
  ColumnType type = ColumnType.text,
  List<String> options = const [],
  bool ordered = false,
}) => ContentField(
  TableColumn(
    name,
    type,
    label: label,
    options: options,
    ordered: ordered,
    readOnly: true,
  ),
  read,
);

/// A choice column whose cells show the label and write the stored key. A
/// cleared or unknown cell is refused, so the table puts the old value back.
ContentField<NoteRef> choiceField(
  String name,
  String label, {
  required List<String> options,
  required Map<String, String> labels,
  required String? Function(NoteRef note) value,
  required Future<void> Function(NoteRef note, String value) write,
}) => ContentField(
  TableColumn(
    name,
    ColumnType.select,
    label: label,
    options: [for (final option in options) labels[option]!],
    ordered: true,
  ),
  (note) => labels[value(note)] ?? '',
  write: (note, cell) =>
      write(note, options.firstWhere((option) => labels[option] == cell)),
);

ContentField<NoteRef> relevanceField(
  Future<void> Function(NoteRef note, String relevance) write,
) => choiceField(
  'relevance',
  'Relevance',
  options: relevanceOptions,
  labels: relevanceLabels,
  value: (note) => note.properties['relevance'] as String?,
  write: write,
);

/// What one triaged note offers, in its menu, on a long press and on a row.
List<ListAction> triageActions(
  NoteRef note, {
  required List<String> statuses,
  required Map<String, String> statusLabels,
  required String status,
  required ValueChanged<String> onOpen,
  required Future<void> Function(NoteRef note, String status) onSetStatus,
  required Future<void> Function(NoteRef note, String relevance) onSetRelevance,
  required String deleteLabel,
  required Future<void> Function(NoteRef note) onDelete,
}) => [
  ListAction('Open', Icons.open_in_new, () => onOpen(note.path)),
  for (final next in statuses)
    ListAction(
      statusLabels[next]!,
      Icons.flag_outlined,
      () => unawaited(onSetStatus(note, next)),
      selected: next == status,
    ),
  for (final next in relevanceOptions)
    ListAction(
      relevanceLabels[next]!,
      Icons.star_outline,
      () => unawaited(onSetRelevance(note, next)),
      selected: next == note.properties['relevance'],
    ),
  ListAction(
    deleteLabel,
    AppIcons.delete,
    () => unawaited(onDelete(note)),
    destructive: true,
  ),
];
