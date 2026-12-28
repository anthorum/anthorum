import 'dart:convert';

import 'models.dart' show NoteRef;
import 'settings_file.dart';
import 'storage.dart';
import 'write_turns.dart';

/// First-party extensions (EXT.3, CX.2; decision 0057 and
/// docs/plans/2026-12-15-core-extensions-plan.md). Their code ships in the app
/// but stays out of sight until the vault has something for them (SIM.4,
/// [extensionsUsed]), so a new vault shows only the core. A person can switch
/// each on or off by hand; the vault records that choice, so every device of
/// the vault agrees, and it wins over what the vault holds. Search and the
/// index always cover every note: an extension that is off hides only its
/// menus, tabs and commands.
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

/// Extensions that only a switch turns on, whatever the vault holds: they are
/// for a developer and for the staff of a lab.
const switchedExtensions = {'olt', 'dev'};

/// One line on what brings each of the others into sight, for the ones that
/// the vault has nothing for yet.
const builtInExtensionStarts = {
  'scan': 'Switch on to scan paper',
  'news': 'Appears with a news bot\'s draft',
  'family': 'Appears with a person\'s parents',
  'research': 'Appears with a saved link',
  'flashcards': 'Appears with the tag flashcards',
  'web': 'Appears with a saved link',
  'books': 'Appears with a book or PDF',
  'highlights': 'Appears with a book',
  'ai': 'Switch on to set up an AI',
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

/// Whether [id] is switched on by hand in this vault; what is no optional
/// built-in is always on. What the vault holds is not asked: see [extensionOn].
Future<bool> extensionEnabled(VaultStorage storage, String id) async =>
    !optionalBuiltInExtensions.containsKey(id) ||
    (await readExtensionChoices(storage))[id] == true;

/// Records the choice for [id], keeping other keys of the file. Null takes the
/// choice back: the extension shows again when the vault has something for it.
Future<void> writeExtensionChoice(
  VaultStorage storage,
  String id,
  bool? enabled,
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
    if (enabled == null) {
      choices.remove(id);
    } else {
      choices[id] = enabled;
    }
    json['enabled'] = choices;
    await storage.writeText(
      extensionSettingsPath,
      '${const JsonEncoder.withIndent('  ').convert(json)}\n',
    );
  });
}

/// Whether [id] is on in a vault with these [choices]. A choice by hand wins;
/// without one it is on when it is among [used] ([extensionsUsed]) and not one
/// of [switchedExtensions].
bool extensionOn(
  Map<String, bool> choices,
  String id, {
  Set<String> used = const {},
}) =>
    !optionalBuiltInExtensions.containsKey(id) ||
    (choices[id] ?? (used.contains(id) && !switchedExtensions.contains(id)));

const _inferredKey = 'inferred';

/// Whether the one-time check for [switchedExtensions] has run (CX.2): a vault
/// from before they had a switch keeps them. A new vault gets the marker from the start.
Future<bool> extensionsInferred(VaultStorage storage) async {
  try {
    final json = await readSettingsMap(storage, extensionSettingsPath);
    return json?[_inferredKey] == 1;
  } catch (_) {
    return false;
  }
}

/// The first content of each extension that a page can hold (SIM.4). Cheap: it
/// reads only what the index has of a page. An AI helper has none: a page never
/// needs one.
final _firstContent = <String, bool Function(NoteRef note)>{
  'family': (note) =>
      note.kind == 'person' &&
      const {
        'parents',
        'adoptive_parents',
        'spouse',
        'partners',
      }.any((field) => _filled(note.properties[field])),
  // The tag of `flashcards.dart`.
  'flashcards': (note) => note.tags.contains('flashcards'),
  'research': (note) =>
      const {'article', 'idea', 'citation'}.contains(note.kind) ||
      // A PDF that was only kept to read is a book, no research.
      (note.kind == 'paper' && !_isBook(note)) ||
      const [
        'articles/',
        'research/',
        'ideas/',
        'projects/thesis/',
      ].any(note.path.startsWith),
  'web': (note) => note.kind == 'article',
  'books': _isBook,
  'highlights': (note) => note.kind == 'book',
  'news': (note) => const {'news-item', 'channel'}.contains(note.kind),
  'scan': (note) =>
      note.kind == 'scan' ||
      (note.kind == 'collection' &&
          note.properties.containsKey('collection_type')),
  'olt': (note) => const {'equipment', 'loan', 'student'}.contains(note.kind),
  'dev': (note) =>
      const {'fact', 'software', 'repository'}.contains(note.kind) ||
      note.properties.containsKey('github'),
};

bool _filled(Object? value) => switch (value) {
  null => false,
  final Iterable<Object?> many => many.any(_filled),
  _ => '$value'.trim().isNotEmpty,
};

/// A page that holds a kept e-book or PDF, or a chapter of one.
bool _isBook(NoteRef note) =>
    note.path.startsWith('notes/books/') ||
    note.fileRefs.any((ref) => _bookFile.hasMatch(ref));

/// Whether the AI settings in [json] name a server or a model: AI helpers have
/// something to work with then.
bool aiIsSetUp(Map<String, dynamic>? json) {
  final servers = json?['connections'], tasks = json?['tasks'];
  return servers is List && servers.isNotEmpty ||
      tasks is Map &&
          tasks.values.any((task) => task is Map && _filled(task['model']));
}

final _bookFile = RegExp('^/*assets/books/');

/// The extensions that [notes] have something for. It stops reading once
/// every one is found.
Set<String> extensionsUsed(Iterable<NoteRef> notes) {
  final found = <String>{};
  final wanted = {..._firstContent};
  for (final note in notes) {
    wanted.removeWhere((id, has) => has(note) && found.add(id));
    if (wanted.isEmpty) break;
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
/// marked as new, so that none is switched on in it. A first start after an update that moves the app state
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
