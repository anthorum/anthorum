import 'dart:convert';

import 'storage.dart';

/// Built-in extensions a vault can switch off (EXT.3). Not every user needs
/// them, so they start off; the vault records the choice so every device of
/// the vault agrees.
const optionalBuiltInExtensions = {
  'olt': 'OpenLabTwin',
  'scan': 'Digitisation',
  'news': 'News desk',
};

/// Built-in commands that belong to a personal pack: they show only once the
/// vault has that pack's module record (Meu português, written by
/// `tool/phrase_notes.py`; EXT.6).
const builtInExtensionPacks = {'pt': 'my-portuguese'};

const extensionSettingsPath = '_system/settings/extensions.json';

/// The vault's choice for each optional built-in extension. An extension the
/// file does not name has no choice yet (absent from the map).
Future<Map<String, bool>> readExtensionChoices(VaultStorage storage) async {
  try {
    if (!await storage.exists(extensionSettingsPath)) return {};
    final json = jsonDecode(await storage.readText(extensionSettingsPath));
    final enabled = json is Map ? json['enabled'] : null;
    if (enabled is! Map) return {};
    return {
      for (final entry in enabled.entries)
        if (entry.key is String &&
            optionalBuiltInExtensions.containsKey(entry.key) &&
            entry.value is bool)
          entry.key as String: entry.value as bool,
    };
  } catch (_) {
    // An unreadable file counts as no choice: the extensions stay off.
    return {};
  }
}

/// Whether [id] is on in this vault: an optional built-in is on only once
/// chosen; anything else is always on.
Future<bool> extensionEnabled(VaultStorage storage, String id) async =>
    !optionalBuiltInExtensions.containsKey(id) ||
    (await readExtensionChoices(storage))[id] == true;

/// Records the choice for [id], keeping other keys of the file.
Future<void> writeExtensionChoice(
  VaultStorage storage,
  String id,
  bool enabled,
) async {
  if (!optionalBuiltInExtensions.containsKey(id)) {
    throw ArgumentError.value(id, 'id', 'not an optional built-in extension');
  }
  Map<String, dynamic> json = {};
  try {
    if (await storage.exists(extensionSettingsPath)) {
      final decoded = jsonDecode(await storage.readText(extensionSettingsPath));
      if (decoded is Map) json = Map<String, dynamic>.from(decoded);
    }
  } catch (_) {
    // Rewrite a broken file from scratch.
  }
  final choices = json['enabled'] is Map
      ? Map<String, dynamic>.from(json['enabled'] as Map)
      : <String, dynamic>{};
  choices[id] = enabled;
  json['enabled'] = choices;
  await storage.writeText(
    extensionSettingsPath,
    '${const JsonEncoder.withIndent('  ').convert(json)}\n',
  );
}
