import 'dart:convert';

import 'package:flutter/foundation.dart' show ValueNotifier;

import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show loadOntology, readSettingsMap;

import 'settings_path.dart';
import 'package:anthorum_core/write_turns.dart';

const kindsSyncPath = '_system/settings/kinds.json';
typedef KindRegistry = Map<String, dynamic>;

Future<KindRegistry> readKindRegistry(VaultStorage storage) async {
  final path = await settingsPathFor(storage, kindsSyncPath);
  return await readSettingsMap(storage, path, now: true) ?? {};
}

/// kinds.json over the domain ontologies' classes, for display: a domain kind
/// gets its icon, label and `is_a` without an entry in kinds.json.
Future<KindRegistry> readKindsWithOntology(
  VaultStorage storage, {
  List<Object?>? domains,
}) async {
  final merged = <String, dynamic>{};
  for (final document in [
    ...(domains ?? (await loadOntology(storage)).domains),
    {'classes': await readKindRegistry(storage)},
  ]) {
    final classes = (document as Map)['classes'];
    if (classes is! Map) continue;
    classes.forEach((kind, entry) {
      if (kind is String && entry is Map) {
        merged[kind] = {...?(merged[kind] as Map?), ...entry};
      }
    });
  }
  return merged;
}

Future<KindRegistry> writeKindRegistryEntry(
  VaultStorage storage,
  String kind, {
  required String icon,
  required String label,
}) async {
  final path = await settingsPathFor(storage, kindsSyncPath);
  return inWriteTurn(storage, path, () async {
    // Read before editing so other kinds and unknown properties survive.
    final registry = await readKindRegistry(storage);
    registry[kind] = {
      if (registry[kind] is Map) ...registry[kind] as Map,
      'icon': icon,
      'label': label,
    };
    await storage.createDirectory('_system/settings');
    await storage.writeText(
      path,
      const JsonEncoder.withIndent('  ').convert(registry),
    );
    return registry;
  });
}

/// The active vault's registry. HomeScreen listens for changes to repaint icons.
final kindRegistry = ValueNotifier<KindRegistry>(const {});

/// The active vault's ontology documents (without the core), `user.json` last,
/// as `loadOntology` returns them in `domains`.
final ontologyDomains = ValueNotifier<List<Object?>>(const []);
