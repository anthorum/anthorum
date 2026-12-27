import 'dart:convert';

import 'settings_file.dart';
import 'storage.dart';
import 'write_turns.dart';

/// First-party extensions a vault switches on or off (EXT.3, CX.2; decision
/// 0057 and docs/plans/2026-12-15-core-extensions-plan.md). Their code ships
/// in the app but stays out of sight until the vault turns them on, so a new
/// vault shows only the core. The vault records the choice so every device
/// of the vault agrees. Search and the index always cover every note: an
/// extension that is off hides only its menus, tabs and commands.
const optionalBuiltInExtensions = {
  'olt': 'OpenLabTwin',
  'scan': 'Digitisation',
  'news': 'News desk',
  'family': 'Family tree',
  'research': 'Research',
  'flashcards': 'Flashcards',
  'web': 'Save from the web',
  'books': 'Books and PDFs',
  'highlights': 'Book highlights',
  'ai': 'AI helpers',
  'dev': 'Developer',
};

/// One line on what each extension adds, for Settings > Extensions.
const builtInExtensionSummaries = {
  'olt': 'Lab loans, students and /loan',
  'scan': 'Scan paper into collections',
  'news': 'Decide a news bot\'s drafts and channels',
  'family': 'Family tree views on people',
  'research': 'Papers, citations, articles, PDF builds',
  'flashcards': 'Learn words and facts, spaced over days',
  'web': 'Keep the whole text of a web page',
  'books': 'Turn e-books and PDFs into pages',
  'highlights': 'Marked passages from Kindle and others',
  'ai': 'Fill info, suggestions, transcription, OCR by the AI you connect',
  'dev': 'GitHub sources, repo maps, agent memory, more Maintenance tools',
};

/// Built-in command groups that belong to an extension: GitHub issue
/// commands show only with Developer on.
const commandGroupExtension = {'github': 'dev'};

/// Built-in commands that belong to a personal pack: they show only once the
/// vault has that pack's module record (Meu português, written by
/// `tool/phrase_notes.py`; EXT.6).
const builtInExtensionPacks = {'pt': 'my-portuguese'};

const extensionSettingsPath = '_system/settings/extensions.json';

/// The vault's choice for each optional built-in extension. An extension the
/// file does not name has no choice yet (absent from the map). A file that
/// can't be read now counts as no choice too, or throws with [orThrow].
Future<Map<String, bool>> readExtensionChoices(
  VaultStorage storage, {
  bool orThrow = false,
}) async {
  try {
    final json = await readSettingsMap(storage, extensionSettingsPath);
    final enabled = json?['enabled'];
    if (enabled is! Map) return {};
    return {
      for (final entry in enabled.entries)
        if (entry.key is String &&
            optionalBuiltInExtensions.containsKey(entry.key) &&
            entry.value is bool)
          entry.key as String: entry.value as bool,
    };
  } on UnreadableSettings {
    // A damaged file counts as no choice: the extensions stay off.
    return {};
  } catch (_) {
    if (orThrow) rethrow;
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
  return inWriteTurn(storage, extensionSettingsPath, () async {
    final Map<String, dynamic> json =
        await readSettingsMap(storage, extensionSettingsPath) ?? {};
    final choices = json['enabled'] is Map
        ? Map<String, dynamic>.from(json['enabled'] as Map)
        : <String, dynamic>{};
    choices[id] = enabled;
    json['enabled'] = choices;
    await storage.writeText(
      extensionSettingsPath,
      '${const JsonEncoder.withIndent('  ').convert(json)}\n',
    );
  });
}

/// Whether [id] is on in this vault for an already-read [choices] map.
bool extensionOn(Map<String, bool> choices, String id) =>
    !optionalBuiltInExtensions.containsKey(id) || choices[id] == true;

const _inferredKey = 'inferred';

/// Whether the one-time check of what this vault already uses has run
/// (CX.2). A new vault gets the marker from the start.
Future<bool> extensionsInferred(VaultStorage storage) async {
  try {
    final json = await readSettingsMap(storage, extensionSettingsPath);
    return json?[_inferredKey] == 1;
  } catch (_) {
    return false;
  }
}

/// What a vault already uses, from its notes and settings: the extensions
/// that a vault made before the core split needs so it loses nothing (CX.2).
/// [kinds] and [paths] come from the index; [properties] are the notes'
/// property names; [hasFlashcards] says a page has the flashcards tag.
Set<String> inferExtensions({
  required Iterable<({String kind, String path, Iterable<String> properties})>
  notes,
  bool hasAiSettings = false,
  bool hasMounts = false,
  bool hasFlashcards = false,
}) {
  const researchKinds = {'paper', 'article', 'idea', 'citation'};
  const researchPrefixes = [
    'articles/',
    'research/',
    'ideas/',
    'projects/thesis/',
  ];
  const oltKinds = {'equipment', 'loan', 'student'};
  const newsKinds = {'news-item', 'channel'};
  const devKinds = {'fact', 'software', 'repository'};
  const familyFields = {'parents', 'adoptive_parents', 'spouse', 'partners'};
  final found = <String>{};
  if (hasAiSettings) found.add('ai');
  if (hasMounts) found.add('dev');
  if (hasFlashcards) found.add('flashcards');
  for (final note in notes) {
    final kind = note.kind;
    if (researchKinds.contains(kind) ||
        researchPrefixes.any(note.path.startsWith)) {
      found.add('research');
    }
    if (oltKinds.contains(kind)) found.add('olt');
    if (newsKinds.contains(kind)) found.add('news');
    if (devKinds.contains(kind) || note.properties.contains('github')) {
      found.add('dev');
    }
    if (kind == 'person' && note.properties.any(familyFields.contains)) {
      found.add('family');
    }
  }
  return found;
}

/// Turns on [found] for every extension the vault has no choice for yet,
/// and marks the check as done so it never runs again. Explicit choices,
/// on or off, stay as they are.
Future<void> applyInferredExtensions(
  VaultStorage storage,
  Set<String> found,
) async {
  return inWriteTurn(storage, extensionSettingsPath, () async {
    final Map<String, dynamic> json =
        await readSettingsMap(storage, extensionSettingsPath) ?? {};
    final choices = json['enabled'] is Map
        ? Map<String, dynamic>.from(json['enabled'] as Map)
        : <String, dynamic>{};
    for (final id in found) {
      if (optionalBuiltInExtensions.containsKey(id)) {
        choices.putIfAbsent(id, () => true);
      }
    }
    json['enabled'] = choices;
    json[_inferredKey] = 1;
    await storage.writeText(
      extensionSettingsPath,
      '${const JsonEncoder.withIndent('  ').convert(json)}\n',
    );
  });
}

/// True for a vault that has never been used: no extension choices saved
/// and no notes, daily pages or articles yet. Only such a vault is
/// set to the core alone. A first start after an update that moves the app state
/// into the Anthorum folder opens an existing vault, which must keep its
/// extensions (found on the PC, 0.43.2: a question asked there switched
/// every extension off, on every synced device).
Future<bool> vaultIsFresh(VaultStorage storage) async {
  if (await storage.exists(extensionSettingsPath)) return false;
  for (final folder in const ['daily', 'notes', 'articles']) {
    if (!await storage.exists(folder)) continue;
    final entries = await storage.list(path: folder);
    if (entries.any((e) => e.path.split('/').last != '.DS_Store')) {
      return false;
    }
  }
  return true;
}

String moduleRecordPath(String id) => '_system/modules/$id.json';
