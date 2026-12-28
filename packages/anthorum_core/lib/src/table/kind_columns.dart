import '../diagram/family_notes.dart' show familyFields;
import '../models.dart';
import '../ontology.dart';
import 'column_types.dart';
import 'table_data.dart';

bool looksSecretKey(String key) {
  final lower = key.toLowerCase();
  return lower.startsWith('login') ||
      [
        'password',
        'passwd',
        'pswrd',
        'secret',
        'token',
        'api_key',
        'apikey',
      ].any(lower.contains);
}

const _acronyms = {'llm', 'url', 'id', 'api', 'pdf', 'doi', 'isbn'};

/// `llm_provider` -> `LLM provider`: what a column without a slot label shows.
String readableFieldName(String key) {
  final words = [
    for (final w in key.split('_'))
      _acronyms.contains(w.toLowerCase()) ? w.toUpperCase() : w,
  ].join(' ');
  return words.isEmpty ? words : words[0].toUpperCase() + words.substring(1);
}

/// A field's shown name: the slot's label unless it equals the key, else [readableFieldName].
String fieldTitle(Map<String, Object?>? slot, String key) =>
    slot?['label'] is String && slot?['label'] != key
    ? slot!['label'] as String
    : readableFieldName(key);

List<TableColumn> columnsForKind(
  Ontology ontology,
  String kind,
  Iterable<NoteRef> notes,
) {
  final columns = <TableColumn>[];
  bool allowed(String key) =>
      key != 'part_of' && key != firstPageField && !looksSecretKey(key);

  for (final key in ontology.fieldsFor(kind).where(allowed)) {
    final slot = ontology.slotFor(kind, key);
    final rawOptions = slot?['options'] is List
        ? (slot?['options'])
        : (slot?['values']);
    final options = rawOptions is List
        ? rawOptions.whereType<String>().toList()
        : <String>[];
    final type = switch (slot?['type']) {
      'entity' => ColumnType.entity,
      'number' => ColumnType.number,
      'date' => ColumnType.date,
      'boolean' => ColumnType.checkbox,
      'url' => ColumnType.url,
      'email' => ColumnType.email,
      _ when rawOptions is List =>
        slot?['max'] == 1 ? ColumnType.select : ColumnType.multiSelect,
      _ => ColumnType.text,
    };
    columns.add(
      TableColumn(
        key,
        type,
        options: options,
        label: fieldTitle(slot, key),
        range: type == ColumnType.entity && slot?['range'] is String
            ? slot!['range'] as String
            : null,
        multiple:
            type == ColumnType.multiSelect ||
            (type == ColumnType.entity && slot?['max'] != 1),
        readOnly: ontology.isManaged(kind, key),
        managed: ontology.isManaged(kind, key),
      ),
    );
  }

  final values = <String, List<Object>>{};
  final listed = columns.map((column) => column.name).toSet();
  for (final note in notes) {
    for (final entry in note.properties.entries) {
      final value = entry.value;
      if (!allowed(entry.key) || listed.contains(entry.key)) continue;
      if (value is String ||
          value is num ||
          value is bool ||
          (value is List && value.every((item) => item is String))) {
        (values[entry.key] ??= []).add(value as Object);
      }
    }
  }
  for (final key in values.keys.toList()..sort()) {
    // Family links can predate the family ontology.
    final family = kind == 'person' && familyFields.contains(key);
    final items = values[key]!;
    final multiple = items.any((value) => value is List);
    var type = multiple
        ? ColumnType.multiSelect
        : detectColumnType(items.map((value) => value.toString()).toList());
    if (!multiple &&
        type == ColumnType.text &&
        items.length == 1 &&
        num.tryParse(items.single.toString()) != null) {
      type = ColumnType.number;
    }
    if (!multiple &&
        {
          ColumnType.select,
          ColumnType.multiSelect,
          ColumnType.relation,
        }.contains(type)) {
      type = ColumnType.text;
    }
    columns.add(
      TableColumn(
        key,
        family ? ColumnType.entity : type,
        label: readableFieldName(key),
        range: family ? 'person' : null,
        multiple: family ? key != 'spouse' : multiple,
        readOnly: ontology.isManaged(kind, key),
        managed: ontology.isManaged(kind, key),
      ),
    );
  }
  return columns;
}
