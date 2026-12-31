import 'dart:async';
import 'dart:convert';

import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        LinkResolutionStatus,
        LinkResolver,
        childrenByParent,
        partOfTargets,
        partOfValue,
        Ontology,
        NoteRef,
        kCoreOntology,
        normalizeTag,
        scanNote,
        replaceDetail;

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'typed_property.dart' show noteLockReason;

class EntityTableSource implements TableSource {
  EntityTableSource({
    required this.kind,
    this.partOfId,
    required this.notes,
    this.registry,
    Ontology? ontology,
    required this.mutateNote,
    required this.createEntity,
    this.packPaths = const {},
  }) : ontology =
           ontology ??
           Ontology([
             kCoreOntology,
             {'classes': registry},
           ]);

  final String kind;
  final String? partOfId;
  final List<NoteRef> Function() notes;
  final Map<String, dynamic>? registry;
  final Ontology ontology;
  final Future<bool> Function(
    String path,
    String Function(String source) mutate,
  )
  mutateNote;
  final Future<NoteRef?> Function(String name, Map<String, String> fields)
  createEntity;
  final Set<String> packPaths;

  TableSettings _settings = const TableSettings();
  List<String>? _paths;
  List<List<String>> _rows = [];
  List<Map<String, Object?>> _stored = [];
  List<TableColumn> _columns = [];
  Map<int, String> _lockedRows = {};
  Map<int, Map<String, Set<String>>> _fixedLinks = {};
  // The resolver of the last load, so a save writes what that load saw.
  ({String id, String title})? Function(String target)? _resolveLink;

  @override
  Future<TableData> load() async {
    final all = notes();
    final links = _linksOf(all);
    final (:resolver, :byPath, notes: _, children: _) = links;
    ({String id, String title})? resolveLink(String target) {
      final resolution = resolver.resolve(target);
      if (resolution.status == LinkResolutionStatus.unresolved) return null;
      // A title shared by several notes resolves to the first of them.
      final path = resolution.status == LinkResolutionStatus.resolved
          ? resolution.path
          : all
                .map((note) => note.path)
                .firstWhere(resolution.candidates.contains, orElse: () => '');
      final note = byPath[path];
      if (note == null || note.id.isEmpty || note.title.trim().isEmpty) {
        return null;
      }
      return (id: note.id, title: note.title);
    }

    // The "Contains N" rule (parent by id, title or alias), plus a literal id
    // for a parent that is not in the index.
    final childPaths = partOfId == null
        ? null
        : {
            for (final note in links.children()[partOfId] ?? const [])
              note.path,
          };
    final matching =
        all
            .where(
              (note) =>
                  note.kind == kind &&
                  (partOfId == null ||
                      childPaths!.contains(note.path) ||
                      note.partOf.contains(partOfId)),
            )
            .toList()
          ..sort(
            (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
          );
    final classColumns = columnsForKind(ontology, kind, matching);
    if (ontology.fieldsFor(kind).isEmpty &&
        !classColumns.any((column) => column.name == 'link')) {
      classColumns.insert(0, const TableColumn('link', ColumnType.text));
    }
    // Part of: header parents first, then parents from `project` or the text,
    // which the table cannot remove.
    _resolveLink = resolveLink;
    final partOfTexts = <String>[];
    _fixedLinks = {};
    for (var i = 0; i < matching.length; i++) {
      final header = partOfTargets(matching[i].properties['part_of']);
      final seen = <String>{};
      final links = <String>[];
      final fixed = <String>{};
      for (final value in [...header, ...matching[i].partOf]) {
        final resolved = resolveLink(value);
        final key = resolved?.id ?? value;
        if (!seen.add(key)) continue;
        if (!header.contains(value)) fixed.add(key);
        links.add(
          resolved == null
              ? '[[$value]]'
              : entityLinkText(resolved.id, resolved.title),
        );
      }
      if (fixed.isNotEmpty) _fixedLinks[i] = {'part_of': fixed};
      partOfTexts.add(links.join(', '));
    }
    _paths = [for (final note in matching) note.path];
    _lockedRows = {
      for (var i = 0; i < matching.length; i++)
        i: ?noteLockReason(matching[i], packPaths),
    };
    _stored = [for (final note in matching) Map.of(note.properties)];
    _columns = [
      const TableColumn('Title', ColumnType.text, readOnly: true),
      for (final column in classColumns)
        () {
          final type = _settings.types[column.name] ?? column.type;
          final choices = <String>{...column.options};
          if (type == ColumnType.select || type == ColumnType.multiSelect) {
            for (final properties in _stored) {
              final value = cellText(properties[column.name], column);
              if (type == ColumnType.multiSelect) {
                choices.addAll(splitMultiSelect(value));
              } else if (value.isNotEmpty) {
                choices.add(value);
              }
            }
            choices.addAll(_settings.options[column.name] ?? const []);
          }
          return TableColumn(
            column.name,
            type,
            options: choices.toList(),
            label: column.label,
            range: column.range,
            multiple: column.multiple,
            readOnly: column.readOnly,
            managed: column.managed,
          );
        }(),
      const TableColumn(
        'part_of',
        ColumnType.entity,
        label: 'Part of',
        multiple: true,
      ),
      const TableColumn('Tags', ColumnType.multiSelect, readOnly: true),
    ];
    _rows = [
      for (var i = 0; i < matching.length; i++)
        [
          // A note with no title is still a row the user must be able to
          // tell apart: show its file name.
          matching[i].title.trim().isEmpty
              ? matching[i].path
                    .split('/')
                    .last
                    .replaceFirst(RegExp(r'\.typ$'), '')
              : matching[i].title,
          for (final column in _columns.skip(1).take(classColumns.length))
            cellText(_stored[i][column.name], column, resolve: resolveLink),
          partOfTexts[i],
          matching[i].tags
              .where((tag) => tag != normalizeTag(matching[i].kind))
              .join(', '),
        ],
    ];
    return TableData(
      title: kind,
      columns: _columns,
      rows: [for (final row in _rows) List<String>.of(row)],
      rowPaths: [for (final note in matching) note.path],
      rowModified: [for (final note in matching) note.modifiedMillis],
      lockedRows: Map.of(_lockedRows),
      fixedLinks: _fixedLinks,
      canDeleteRows: false,
      fixedColumns: true,
    );
  }

  @override
  Future<SaveResult> save(TableChanges changes) async {
    final paths = _paths;
    if (paths == null ||
        changes.deleted.isNotEmpty ||
        changes.header != null ||
        changes.allRows != null) {
      return SaveResult.failed;
    }
    for (final entry in changes.edited.entries) {
      if (entry.key < 0 ||
          entry.key >= paths.length ||
          entry.value.length != _columns.length) {
        return SaveResult.failed;
      }
      if (_lockedRows.containsKey(entry.key)) return SaveResult.readOnly;
    }
    for (final row in changes.added) {
      if (row.length != _columns.length || row.first.trim().isEmpty) {
        return SaveResult.failed;
      }
    }
    for (final entry in changes.edited.entries) {
      final path = paths[entry.key];
      final loaded = _rows[entry.key];
      final changed = <int>[
        for (var i = 0; i < _columns.length; i++)
          if (!_columns[i].readOnly && entry.value[i] != loaded[i]) i,
      ];
      if (changed.isEmpty) continue;
      var conflict = false;
      var written = const <String, Object?>{};
      final success = await mutateNote(path, (source) {
        final current = scanNote(path, source).properties;
        for (final i in changed) {
          final key = _columns[i].name;
          if (!_sameStored(current[key], _stored[entry.key][key])) {
            conflict = true;
            return source;
          }
        }
        for (final i in changed) {
          final column = _columns[i];
          final Object? value;
          if (column.name == 'part_of') {
            // Parents from `project` or the text stay where they are.
            final fixed = _fixedLinks[entry.key]?['part_of'] ?? const {};
            final ids = [
              for (final link in entityLinks(entry.value[i]))
                if (!fixed.contains(link.target)) link.target,
            ];
            value = ids.isEmpty
                ? removeProperty
                : partOfValue(ids, _resolveLink ?? (_) => null);
          } else if (column.type == ColumnType.entity) {
            // Only the change is written: the dates and words behind a link
            // ("[[id|Name]] married 1998") are not shown in the cell.
            value = changedLinks(
              current[column.name],
              column,
              before: loaded[i],
              after: entry.value[i],
              resolve: _resolveLink,
            );
          } else {
            value = storedValue(
              entry.value[i],
              column,
              previous: current[column.name],
            );
          }
          source = replaceDetail(
            source,
            column.name,
            value == removeProperty ? null : value,
            path: path,
          );
        }
        // As the page reads it: a line in its text keeps less than was given.
        written = scanNote(path, source).properties;
        return source;
      });
      if (conflict) return SaveResult.changedOnDisk;
      if (!success) return SaveResult.failed;
      for (final i in changed) {
        loaded[i] = entry.value[i];
        _stored[entry.key][_columns[i].name] = written[_columns[i].name];
      }
    }
    for (final row in changes.added) {
      final fields = <String, String>{};
      for (var i = 0; i < _columns.length; i++) {
        if (!_columns[i].readOnly &&
            _columns[i].name != 'part_of' &&
            row[i].isNotEmpty) {
          fields[_columns[i].name] = row[i];
        }
      }
      final created = await createEntity(row.first, fields);
      if (created == null) return SaveResult.failed;
      paths.add(created.path);
      _rows.add(List<String>.of(row));
      _stored.add(Map.of(created.properties));
    }
    return SaveResult.saved;
  }

  @override
  Future<String?> saveCopy(TableChanges changes) async => null;

  @override
  TableSettings get settings => _settings;

  // shortcut: table settings for entity tables are not persisted, add a sidecar under _system/ when asked
  @override
  Future<void> saveSettings(TableSettings settings) async {
    _settings = settings;
  }
}

typedef _Links = ({
  List<NoteRef> notes,
  LinkResolver resolver,
  Map<String, NoteRef> byPath,
  Map<String, List<NoteRef>> Function() children,
});

/// What the last load worked out from all notes. A table is read again after
/// every edit and scan, mostly with the same names and parents: another value
/// in a cell changes neither.
_Links? _lastLinks;

_Links _linksOf(List<NoteRef> notes) {
  final last = _lastLinks;
  if (last != null && last.notes.length == notes.length) {
    var i = 0;
    while (i < notes.length && _sameLinks(notes[i], last.notes[i])) {
      i++;
    }
    if (i == notes.length) return last;
  }
  late final children = childrenByParent(notes);
  return _lastLinks = (
    notes: notes,
    resolver: LinkResolver(notes),
    byPath: {for (final note in notes) note.path: note},
    children: () => children,
  );
}

/// Whether links to and from [a] go where those of [b] go.
bool _sameLinks(NoteRef a, NoteRef b) =>
    identical(a, b) ||
    a.path == b.path &&
        a.id == b.id &&
        a.title == b.title &&
        _sameStored(a.aliases, b.aliases) &&
        _sameStored(a.partOf, b.partOf);

bool _sameStored(Object? a, Object? b) {
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
  return a == b;
}

Future<Set<String>> installedPackPaths(VaultStorage storage) async {
  const directory = '_system/modules';
  if (!await storage.exists(directory)) return {};
  final paths = <String>{};
  for (final entry in await storage.list(path: directory)) {
    if (entry.isDirectory || !entry.path.endsWith('.json')) continue;
    var text = '';
    try {
      text = await storage.readText(entry.path);
      final record = jsonDecode(text);
      if (record is Map && record['files'] is Map) {
        paths.addAll((record['files'] as Map).keys.whereType<String>());
      }
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('read ${entry.path}', error, stack));
      // The files a damaged record still names stay locked.
      for (final name in RegExp(r'"([^"\\]+\.typ)"').allMatches(text)) {
        paths.add(name[1]!);
      }
    }
  }
  return paths;
}
