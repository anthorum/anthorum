import 'dart:convert';

import 'ontology.dart';
import 'storage.dart';
import 'table/kind_columns.dart' show looksSecretKey;

/// Result of adding a field to the vault's user ontology.
enum AddFieldStatus { added, exists, conflict, invalidKey, failed }

/// Adds a field to a class in the vault's own ontology document.
///
/// [type] is a slot type: `string`, `number`, `date`, `boolean`, `url`,
/// `email` or `entity`.
Future<AddFieldStatus> addOntologyField(
  VaultStorage storage, {
  required String kind,
  required String key,
  String type = 'string',
  String? label,
  List<String> options = const [],
  bool multiple = false,
  String? range,
}) async {
  if (!RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(key) || looksSecretKey(key)) {
    return AddFieldStatus.invalidKey;
  }
  try {
    const path = '$ontologyDir/user.json';
    final Object? decoded = await storage.exists(path)
        ? jsonDecode(await storage.readText(path))
        : <String, Object?>{'schema': 1, 'id': 'user'};
    if (decoded is! Map || decoded['schema'] != 1) {
      return AddFieldStatus.failed;
    }
    final document = Map<String, dynamic>.from(decoded);
    final loaded = await loadOntology(storage);
    // The list of fields written below takes the place of the others': one
    // that could not be read now would lose its fields for good.
    if (loaded.problems.isNotEmpty) return AddFieldStatus.failed;
    final existing = loaded.ontology.slotFor(kind, key);
    final fieldExists = loaded.ontology.fieldsFor(kind).contains(key);
    if (label == key) label = null;
    if (existing != null) {
      if ((existing['type'] ?? 'string') != type) {
        return AddFieldStatus.conflict;
      }
      // `part_of` is on every kind without being a class field.
      if (key == 'part_of' || fieldExists) {
        return AddFieldStatus.exists;
      }
    }

    final classes = (document['classes'] ??= <String, dynamic>{}) as Map;
    final classDocument = (classes[kind] ??= <String, dynamic>{}) as Map;
    if (loaded.ontology.classes[kind.trim().toLowerCase()]?['is_a'] == null) {
      classDocument['is_a'] = 'thing';
    }
    classDocument['fields'] = {
      ...loaded.ontology.fieldsFor(kind),
      key,
    }.toList();
    final slots = (document['slots'] ??= <String, dynamic>{}) as Map;
    final global = loaded.ontology.globalSlot(key);
    final domain = global?['domain'];
    final globalApplies =
        domain is! List ||
        domain.any((d) => d is String && loaded.ontology.isA(kind, d));
    if (!loaded.ontology.hasSlot(key)) {
      slots[key] = {
        if (existing != null) ...?(slots[key] as Map?),
        if (existing == null && type != 'string') 'type': type,
        'label': ?label,
        if (options.isNotEmpty) 'options': options,
        if (existing == null && range != null) 'range': range,
        if (existing == null &&
            (options.isNotEmpty || type == 'entity') &&
            !multiple)
          'max': 1,
        if (existing == null) 'domain': [kind],
      };
    } else if (label != null || options.isNotEmpty || !globalApplies) {
      slots['$kind.$key'] = {
        // A slot that does not apply to this kind lends it nothing: its type,
        // options or `managed` mark belong to the other kinds. An override
        // already written is the base: the call changes only what it passes.
        if (slots['$kind.$key'] case final Map override)
          ...override
        else if (globalApplies)
          ...?global,
        if (type != 'string') 'type': type,
        'label': ?label,
        if (options.isNotEmpty) 'options': options,
        'range': ?range,
        if ((options.isNotEmpty || type == 'entity') && !multiple) 'max': 1,
      }..remove('domain');
    }
    if (!await storage.exists(ontologyDir)) {
      await storage.createDirectory(ontologyDir);
    }
    await storage.writeText(
      path,
      '${const JsonEncoder.withIndent('  ').convert(document)}\n',
    );
    return AddFieldStatus.added;
  } catch (_) {
    return AddFieldStatus.failed;
  }
}
