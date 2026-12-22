import 'package:anthorum_core/anthorum_core.dart' show VaultStorage;
import 'package:anthorum_core/table.dart';
import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../table/content_list.dart';
import 'app_icons.dart';
import 'audio_sheets.dart';
import 'constants.dart';
import 'date_format.dart';

/// What the page around a list tells it: where views are kept and how search
/// stands.
typedef ListHost = ({
  VaultStorage? storage,
  Map<String, String> prefs,
  ValueChanged<Map<String, String>>? onPrefsChanged,
  bool searchOpen,
  bool searchReady,
  int searchRevision,
  bool loading,
});

const ListHost _noHost = (
  storage: null,
  prefs: {},
  onPrefsChanged: null,
  searchOpen: false,
  searchReady: true,
  searchRevision: 0,
  loading: false,
);

final _stamp = RegExp(r'^audio-(\d{4})(\d{2})(\d{2})-\d{6}');

DateTime? _recorded(NoteRef note) {
  final match = _stamp.firstMatch(note.id);
  return match == null
      ? DateTime.tryParse(note.date ?? '')
      : DateTime(
          int.parse(match[1]!),
          int.parse(match[2]!),
          int.parse(match[3]!),
        );
}

String _name(NoteRef note) =>
    note.aliases.isEmpty ? note.title : note.aliases.first;

Duration? _length(NoteRef note) {
  final ms = note.properties['duration_ms'];
  return ms is int ? Duration(milliseconds: ms) : null;
}

String _app(NoteRef note) {
  final app = note.properties['source_app'];
  return app is String ? app : '';
}

/// Library > Audio: every `kind: audio` note, newest first, plus record/import.
class AudioShelf extends StatelessWidget {
  const AudioShelf({
    super.key,
    required this.notes,
    required this.onOpen,
    required this.onRecord,
    required this.onImport,
    this.onDelete,
    this.searchPaths,
    this.host = _noHost,
  });

  final Future<Set<String>> Function(String query)? searchPaths;

  final List<NoteRef> notes;
  final ValueChanged<NoteRef> onOpen;
  final VoidCallback onRecord;
  final VoidCallback onImport;

  /// Asks before it deletes.
  final ValueChanged<NoteRef>? onDelete;
  final ListHost host;

  @override
  Widget build(BuildContext context) {
    final audio = [
      for (final n in notes)
        if (n.kind == 'audio') n,
    ]..sort((a, b) => b.id.compareTo(a.id)); // ids carry the timestamp
    final days = [for (final n in audio) ?_recorded(n)]
      ..sort((a, b) => b.compareTo(a));
    List<String> choices(Iterable<String> values) =>
        values.where((v) => v.isNotEmpty).toSet().toList()..sort();
    return ContentList<NoteRef>(
      name: 'audio',
      title: 'Audio',
      icon: Icons.graphic_eq,
      items: audio,
      fields: [
        ContentField(
          const TableColumn('name', ColumnType.text, label: 'Name'),
          _name,
        ),
        ContentField(
          const TableColumn(
            'recorded',
            ColumnType.date,
            label: 'Recorded',
            readOnly: true,
          ),
          (n) => switch (_recorded(n)) {
            null => '',
            final day => isoDay(day),
          },
        ),
        ContentField(
          TableColumn(
            'month',
            ColumnType.select,
            label: 'Month',
            options: {for (final day in days) monthYear(day)}.toList(),
            ordered: true,
            readOnly: true,
          ),
          (n) => switch (_recorded(n)) {
            null => '',
            final day => monthYear(day),
          },
        ),
        ContentField(
          const TableColumn(
            'minutes',
            ColumnType.number,
            label: 'Minutes',
            readOnly: true,
          ),
          (n) => switch (_length(n)) {
            null => '',
            final length => (length.inSeconds / 60).toStringAsFixed(1),
          },
        ),
        ContentField(
          TableColumn(
            'app',
            ColumnType.select,
            label: 'App',
            options: choices(audio.map(_app)),
            readOnly: true,
          ),
          _app,
        ),
        ContentField(
          TableColumn(
            'tags',
            ColumnType.multiSelect,
            label: 'Tags',
            options: choices([for (final n in audio) ...n.tags]),
            readOnly: true,
          ),
          (n) => joinMultiSelect(n.tags),
        ),
        // Search finds a recording by the names the list does not show.
        ContentField(
          const TableColumn(
            'also',
            ColumnType.text,
            label: 'Also named',
            readOnly: true,
          ),
          (n) => n.aliases.isEmpty
              ? ''
              : [n.title, ...n.aliases.skip(1)].join(' · '),
        ),
      ],
      pathOf: (n) => n.path,
      modifiedOf: (n) => n.modifiedMillis,
      onOpen: onOpen,
      chipFields: const ['month'],
      cardOf: (context, n) => ContentCard(
        leading: const Icon(Icons.graphic_eq, size: kIcon),
        title: _name(n),
        subtitle: [
          if (n.aliases.isNotEmpty) n.title,
          if (_length(n) case final length?) formatClock(length),
        ].join(' · '),
        actions: () => _actions(n),
        onOpen: () => onOpen(n),
      ),
      pictureOf: (_) => const Icon(Icons.graphic_eq, size: kIcon),
      actionsOf: _actions,
      addActions: [
        ListAction('Record', Icons.mic, onRecord),
        ListAction('Import file', Icons.audio_file_outlined, onImport),
      ],
      emptyTitle: 'No recordings yet',
      emptyHint: 'Record or import audio to get started.',
      loading: host.loading,
      storage: host.storage,
      prefs: host.prefs,
      onPrefsChanged: host.onPrefsChanged,
      searchOpen: host.searchOpen,
      searchPaths: searchPaths,
      searchReady: host.searchReady,
      searchRevision: host.searchRevision,
    );
  }

  List<ListAction> _actions(NoteRef note) => [
    ListAction('Open', Icons.open_in_new, () => onOpen(note)),
    if (onDelete case final delete?)
      ListAction(
        'Delete',
        AppIcons.delete,
        () => delete(note),
        destructive: true,
      ),
  ];
}
