import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'ai_pack.dart';
import 'extension_settings.dart'
    show
        extensionSettingsPath,
        extensionEnabled,
        moduleRecordPath,
        optionalBuiltInExtensions,
        readExtensionChoices,
        writeExtensionChoice;
import 'ontology.dart' show ontologyDir;
import 'scanner.dart' show locateTypstCalls, taskField;
import 'short_commands.dart' show parseShortCommands;
import 'settings_file.dart';
import 'storage.dart';
import 'write_turns.dart';

/// A data-only content pack (`*.anthorumpack`, a zip): `manifest.json`, notes
/// under `notes/`, files under `assets/`, and optionally `ontology.json`, the
/// pack's domain ontology (see ontology.dart). Nothing in a pack executes.
///
/// Install targets sit inside synced vault prefixes (a new top-level dir would
/// silently not sync): `notes/x` -> `projects/<id>/x`, `assets/x` ->
/// `assets/modules/<id>/x`, `ontology.json` ->
/// `_system/settings/ontology/<id>.json`. Notes may use these tokens, replaced at install:
/// `{{id}}` (the pack id) and `{{due:N}}` (start date + N days, ISO).
///
/// A `kind: vault` pack is a whole vault instead: every file sits under
/// `vault/<vault path>`, tokens stay as they are, and it is never installed
/// into an existing vault ([installModule] refuses it).
class ModulePack {
  ModulePack._(
    this.id,
    this.name,
    this.version,
    this.unit,
    this.files, {
    this.commands,
    this.requiresBuiltin = const [],
    this.requiresApp,
    this.aiSettings,
    this.kind = 'module',
  });

  final String id;
  final String name;
  final String version;
  final String unit;

  /// `module` (installed into a vault) or `vault` (a vault of its own).
  final String kind;
  bool get isVault => kind == 'vault';

  /// A vault pack's files by vault path; empty for a module pack.
  Map<String, Uint8List> get vaultFiles => {
    if (isVault)
      for (final e in files.entries) e.key.substring(6): e.value,
  };

  /// Pack-relative path -> bytes, already hash-verified.
  final Map<String, Uint8List> files;

  /// The manifest's `commands` list (ADR 0005), validated; kept in the module
  /// record so `loadShortCommands` lists them. Null when the pack has none.
  final List<Object?>? commands;

  /// First-party extensions this pack needs (`requires.builtin`, decision
  /// 0057): installing the pack turns them on, removing the last pack that
  /// needs one takes that back. The code is in the app; the pack brings data.
  final List<String> requiresBuiltin;

  /// Lowest app version the pack needs (`requires.app`, e.g. `>=0.41.0`),
  /// shown before install. Check it with [appSatisfies].
  final String? requiresApp;

  /// The pack's piece of AI settings (`settings/ai.json`, ai_pack.dart),
  /// validated; merged into `_system/settings/ai.json` at install, never
  /// installed as a file. Null when the pack has none.
  final Map<String, Object?>? aiSettings;

  static final _idPattern = RegExp(r'^[a-z0-9][a-z0-9-]{0,63}$');

  /// [archive] maps zip entry names to bytes. Throws [FormatException].
  factory ModulePack.parse(Map<String, Uint8List> archive) {
    final raw = archive['manifest.json'];
    if (raw == null) throw const FormatException('manifest.json is missing');
    final Object? manifest;
    try {
      manifest = jsonDecode(utf8.decode(raw));
    } on FormatException catch (e) {
      throw FormatException('manifest.json is not valid JSON: ${e.message}');
    }
    if (manifest is! Map || manifest['schema'] != 1) {
      throw const FormatException('Unsupported pack schema');
    }
    final id = manifest['id'];
    if (id is! String || !_idPattern.hasMatch(id)) {
      throw const FormatException('Pack id must match [a-z0-9-]');
    }
    final unit = manifest['unit'] ?? 'tasks';
    if (unit is! String) throw const FormatException('unit must be a string');
    final kind = manifest['kind'] ?? 'module';
    if (kind != 'module' && kind != 'vault') {
      throw const FormatException('kind must be module or vault');
    }
    final isVault = kind == 'vault';
    final listed = manifest['files'];
    if (listed is! List) throw const FormatException('files must be a list');
    final files = <String, Uint8List>{};
    for (final entry in listed) {
      if (entry is! Map ||
          entry['path'] is! String ||
          entry['sha256'] is! String) {
        throw const FormatException('Each file needs path and sha256');
      }
      final path = entry['path'] as String;
      final supported = isVault
          ? path.startsWith('vault/') && _vaultPackAllows(path.substring(6))
          : path.startsWith('notes/') ||
                path.startsWith('assets/') ||
                path == 'ontology.json' ||
                path == aiSettingsPiecePath;
      if (!supported || !isSafeVaultPath(path)) {
        throw FormatException('Unsafe or unsupported pack path: $path');
      }
      final bytes = archive[path];
      if (bytes == null) throw FormatException('Listed file missing: $path');
      if (sha256.convert(bytes).toString() != entry['sha256']) {
        throw FormatException('Hash mismatch: $path');
      }
      // Read now: a note that fails at install would leave half a pack.
      if (path.endsWith('.typ') && path.startsWith('notes/')) {
        try {
          utf8.decode(bytes);
        } on FormatException {
          throw FormatException('Not UTF-8 text: $path');
        }
      }
      files[path] = bytes;
    }
    final unlisted = archive.keys.where(
      (k) => k != 'manifest.json' && !files.containsKey(k) && !k.endsWith('/'),
    );
    if (unlisted.isNotEmpty) {
      throw FormatException('Unlisted file in pack: ${unlisted.first}');
    }
    final name = manifest['name'] ?? id;
    final version = manifest['version'] ?? '0';
    if (name is! String || version is! String) {
      throw const FormatException('name and version must be strings');
    }
    final requires = manifest['requires'];
    final builtin = <String>[];
    String? requiresApp;
    if (requires != null) {
      if (requires is! Map) {
        throw const FormatException('requires must be an object');
      }
      final app = requires['app'];
      if (app != null && app is! String) {
        throw const FormatException('requires.app must be a string');
      }
      requiresApp = app as String?;
      final ids = requires['builtin'] ?? const [];
      if (ids is! List) {
        throw const FormatException('requires.builtin must be a list');
      }
      for (final id in ids) {
        if (id is! String || !optionalBuiltInExtensions.containsKey(id)) {
          throw FormatException('Unknown built-in extension: $id');
        }
        builtin.add(id);
      }
    }
    final commands = manifest['commands'];
    if (isVault && commands != null) {
      throw const FormatException('A vault pack may not have commands');
    }
    parseShortCommands(commands, extension: id, extensionName: name);
    return ModulePack._(
      id,
      name,
      version,
      unit,
      files,
      commands: commands == null ? null : List<Object?>.from(commands as List),
      requiresBuiltin: builtin,
      requiresApp: requiresApp,
      aiSettings: files.containsKey(aiSettingsPiecePath)
          ? validateAiSettingsPiece(_json(files[aiSettingsPiecePath]!))
          : null,
      kind: kind as String,
    );
  }

  String targetOf(String packPath) => packPath == 'ontology.json'
      ? '$ontologyDir/$id.json'
      : packPath.startsWith('notes/')
      ? 'projects/$id/${packPath.substring(6)}'
      : 'assets/modules/$id/${packPath.substring(7)}';

  /// Whether any note counts its days from the start date; if not, there is no
  /// date to ask for.
  bool get hasDates => files.entries.any(
    (e) =>
        e.key.startsWith('notes/') &&
        e.key.endsWith('.typ') &&
        utf8.decode(e.value, allowMalformed: true).contains('{{due:'),
  );

  /// Installed bytes: notes get tokens resolved; other files are verbatim.
  Uint8List render(String packPath, DateTime start) {
    final bytes = files[packPath]!;
    if (!packPath.startsWith('notes/') || !packPath.endsWith('.typ')) {
      return bytes;
    }
    final text = utf8.decode(bytes).replaceAll('{{id}}', id).replaceAllMapped(
      RegExp(r'\{\{due:(\d+)\}\}'),
      (m) {
        final d = DateTime.utc(
          start.year,
          start.month,
          start.day + int.parse(m[1]!),
        );
        return _iso(d);
      },
    );
    return Uint8List.fromList(utf8.encode(text));
  }
}

/// What a downloaded vault may hold under `_system/`: never AI servers,
/// mounts, sync settings, jobs or worker files. Upper case is compared so a
/// case-insensitive disk can't turn another spelling into `_system/`.
bool _vaultPackAllows(String path) {
  if (!isSafeVaultPath(path)) return false;
  if (path.split('/').any((part) => part.startsWith('.'))) return false;
  final top = path
      .split('/')
      .first
      .toUpperCase()
      .replaceFirst(RegExp(r'[. ]+$'), '');
  if (top == '_INDEX') return false;
  if (top != '_SYSTEM') return true;
  return path.startsWith('_system/databases/') ||
      path.startsWith('_system/templates/') ||
      const {
        '_system/bibliography.yml',
        '_system/favorites.json',
        '_system/saved-searches.json',
        '_system/settings/extensions.json',
      }.contains(path);
}

/// Whether [appVersion] (build metadata ignored) meets a pack's `requires.app`.
/// Only the `>=x.y.z` form is read; anything else is false.
bool appSatisfies(String? requiresApp, String appVersion) {
  if (requiresApp == null) return true;
  final version = RegExp(r'^(\d+)\.(\d+)\.(\d+)$');
  final need = requiresApp.startsWith('>=')
      ? version.firstMatch(requiresApp.substring(2).trim())
      : null;
  final have = version.firstMatch(appVersion.split('+').first);
  if (need == null || have == null) return false;
  for (var i = 1; i <= 3; i++) {
    final order = BigInt.parse(have[i]!).compareTo(BigInt.parse(need[i]!));
    if (order != 0) return order > 0;
  }
  return true;
}

Object? _json(Uint8List bytes) {
  try {
    return jsonDecode(utf8.decode(bytes));
  } on FormatException catch (e) {
    throw FormatException(
      '$aiSettingsPiecePath is not valid JSON: ${e.message}',
    );
  }
}

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class ModuleInstallResult {
  const ModuleInstallResult({required this.written, required this.skipped});

  /// Vault paths written or deleted.
  final List<String> written;

  /// Vault paths left alone: the user edited them, or they pre-existed
  /// without belonging to this pack.
  final List<String> skipped;
}

class InstalledModule {
  const InstalledModule({
    required this.id,
    required this.name,
    this.start,
    this.unit = 'tasks',
    this.version = '0',
    this.github,
    this.updateAvailableVersion,
    this.updateCheckedAt,
  });

  final String version;
  final String? github;
  final String? updateAvailableVersion;
  final DateTime? updateCheckedAt;
  final String id;
  final String name;
  final DateTime? start;
  final String unit;
}

/// Lists installed records, including older records without a name or start.
Future<List<InstalledModule>> listInstalledModules(VaultStorage storage) async {
  final modules = <InstalledModule>[];
  for (final entry in await storage.list(path: '_system/modules')) {
    if (entry.isDirectory || !entry.path.endsWith('.json')) continue;
    final id = entry.path.split('/').last.replaceFirst(RegExp(r'\.json$'), '');
    if (!ModulePack._idPattern.hasMatch(id)) continue;
    // One damaged record must not hide the others: it is listed by its id.
    Map record = const {};
    try {
      final json = jsonDecode(await storage.readText(entry.path));
      if (json is Map) record = json;
    } on FormatException {
      // Listed below.
    }
    String? text(Object? value) => value is String ? value : null;
    modules.add(
      InstalledModule(
        id: id,
        name: text(record['name']) ?? id,
        version: text(record['version']) ?? '0',
        github: record['source'] is Map
            ? text((record['source'] as Map)['github'])
            : null,
        updateAvailableVersion: text(record['updateAvailableVersion']),
        updateCheckedAt: DateTime.tryParse(
          text(record['updateCheckedAt']) ?? '',
        ),
        unit: text(record['unit']) ?? 'tasks',
        start: DateTime.tryParse(text(record['start']) ?? ''),
      ),
    );
  }
  modules.sort((a, b) => a.id.compareTo(b.id));
  return modules;
}

Future<Map<String, String>> _readRecord(VaultStorage s, String id) async {
  final path = moduleRecordPath(id);
  if (!await s.exists(path)) return {};
  final json = jsonDecode(await s.readText(path));
  final files = json is Map ? json['files'] : null;
  if (files is! Map) throw FormatException('$path lists no files');
  return {for (final e in files.entries) e.key as String: e.value as String};
}

/// Idempotent: reinstalling rewrites only files still byte-identical to what
/// this module installed (so upgrades never clobber user edits) and creates
/// missing ones. A pre-existing file the module did not install is never
/// overwritten. Throws [ArgumentError] for a vault pack, which must never be
/// written into an existing vault.
Future<ModuleInstallResult> installModule(
  VaultStorage storage,
  ModulePack pack,
  DateTime start, {
  String? github,
}) async {
  if (pack.isVault) {
    throw ArgumentError.value(pack.id, 'pack', 'is a vault pack');
  }
  final recordPath = moduleRecordPath(pack.id);
  var record = <String, dynamic>{};
  var owned = <String, String>{};
  try {
    owned = await _readRecord(storage, pack.id);
    if (await storage.exists(recordPath)) {
      record = Map<String, dynamic>.from(
        jsonDecode(await storage.readText(recordPath)) as Map,
      );
    }
  } on FormatException {
    // Installing again repairs a damaged record: files that are not the
    // pack's own text count as the user's and stay.
    owned = {};
  }
  // A settings file that can't take its part stops the install before the
  // first file is written, not halfway.
  if (pack.aiSettings != null || _aiChanges(record).isNotEmpty) {
    await checkAiSettingsReadable(storage);
  }
  if (pack.requiresBuiltin.isNotEmpty) {
    await readSettingsMap(storage, extensionSettingsPath);
  }
  final installed = <String, String>{};
  final written = <String>[];
  final skipped = <String>[];
  final packFiles = pack.files.keys.where((p) => p != aiSettingsPiecePath);
  final targets = packFiles.map(pack.targetOf).toSet();
  for (final entry in owned.entries) {
    if (targets.contains(entry.key)) continue;
    await _deleteOwn(storage, entry, written, skipped);
  }
  for (final packPath in packFiles) {
    final target = pack.targetOf(packPath);
    final bytes = pack.render(packPath, start);
    final digest = sha256.convert(bytes).toString();
    await inWriteTurn(storage, target, () async {
      if (await storage.exists(target)) {
        final current = await storage.hash(target);
        if (current == digest) {
          installed[target] = digest;
          return;
        }
        if (owned[target] != current) {
          skipped.add(target);
          if (owned.containsKey(target)) installed[target] = owned[target]!;
          return;
        }
      }
      await storage.writeBytes(target, bytes);
      installed[target] = digest;
      written.add(target);
    });
  }
  // Built-ins this pack switches on; an upgrade keeps the earlier list, so
  // uninstall turns off only what a pack turned on, never a user's choice.
  final earlier = {...?(record['turnedOn'] as List?)?.whereType<String>()};
  final turnedOn = <String>{
    ...earlier,
    for (final builtin in pack.requiresBuiltin)
      if (!await extensionEnabled(storage, builtin)) builtin,
  }.toList();
  final priorChoices = Map<String, dynamic>.from(record['priorChoices'] as Map? ?? {});
  final choices = await readExtensionChoices(storage);
  for (final builtin in turnedOn) {
    if (!priorChoices.containsKey(builtin)) {
      // Switched on by a version that kept no choice: it is on now because of
      // the pack.
      priorChoices[builtin] = earlier.contains(builtin)
          ? null
          : choices[builtin];
    }
  }
  // AI settings: an upgrade first takes back what the older version set.
  final earlierAi = _aiChanges(record);
  final aiChanges = pack.aiSettings == null && earlierAi.isEmpty
      ? const <AiPieceChange>[]
      : await installAiSettingsPiece(
          storage,
          pack.id,
          pack.aiSettings ?? const {},
          earlier: earlierAi,
        );
  await storage.writeText(
    moduleRecordPath(pack.id),
    jsonEncode({
      ...record,
      'aiSettings': aiChanges.isEmpty
          ? null
          : [for (final c in aiChanges) c.toJson()],
      'updateAvailableVersion': null,
      'moving': null,
      if (github != null)
        'source': {...?(record['source'] as Map?), 'github': github},
      'id': pack.id,
      'name': pack.name,
      'version': pack.version,
      'unit': pack.unit,
      'start': _iso(start),
      'files': installed,
      'commands': pack.commands,
      // Also when empty: the older version's list must not stay.
      'requires': pack.requiresBuiltin.isEmpty
          ? null
          : {'builtin': pack.requiresBuiltin},
      if (turnedOn.isNotEmpty) 'turnedOn': turnedOn,
      if (turnedOn.isNotEmpty) 'priorChoices': priorChoices,
    }),
  );
  for (final builtin in turnedOn) {
    await writeExtensionChoice(storage, builtin, true);
  }
  return ModuleInstallResult(written: written, skipped: skipped);
}

/// Deletes the file of [entry] when it still has the hash it was installed
/// with, and says so in [written]; one that was changed goes to [skipped].
Future<void> _deleteOwn(
  VaultStorage storage,
  MapEntry<String, String> entry,
  List<String> written,
  List<String> skipped,
) => inWriteTurn(storage, entry.key, () async {
  if (!await storage.exists(entry.key)) return;
  if (await storage.hash(entry.key) == entry.value) {
    await storage.delete(entry.key);
    written.add(entry.key);
  } else {
    skipped.add(entry.key);
  }
});

/// Deletes only files still identical to what was installed.
Future<ModuleInstallResult> uninstallModule(
  VaultStorage storage,
  String id,
) async {
  final owned = await _readRecord(storage, id);
  final released = await _requiredBuiltins(storage, id, 'turnedOn');
  if (released.isNotEmpty) {
    await readSettingsMap(storage, extensionSettingsPath);
  }
  final written = <String>[];
  final skipped = <String>[];
  final recordPath = moduleRecordPath(id);
  var priorChoices = <String, dynamic>{};
  if (await storage.exists(recordPath)) {
    final record = jsonDecode(await storage.readText(recordPath));
    if (record is Map && record['priorChoices'] is Map) {
      priorChoices = Map<String, dynamic>.from(record['priorChoices'] as Map);
    }
    final changes = _aiChanges(jsonDecode(await storage.readText(recordPath)));
    final kept = await uninstallAiSettingsPiece(storage, id, changes);
    if (changes.isNotEmpty) {
      (kept.isEmpty ? written : skipped).add(aiSettingsFile);
    }
  }
  for (final entry in owned.entries) {
    await _deleteOwn(storage, entry, written, skipped);
  }
  final directories = <String>{};
  for (final path in owned.keys) {
    if (!isSafeVaultPath(path) ||
        !(path.startsWith('projects/$id/') ||
            path.startsWith('assets/modules/$id/'))) {
      continue;
    }
    var parent = path.substring(0, path.lastIndexOf('/'));
    while (parent != 'projects' && parent != 'assets/modules') {
      directories.add(parent);
      parent = parent.substring(0, parent.lastIndexOf('/'));
    }
  }
  final deepestFirst = directories.toList()
    ..sort((a, b) => b.split('/').length.compareTo(a.split('/').length));
  for (final path in deepestFirst) {
    await storage.deleteEmptyDirectory(path);
  }
  if (await storage.exists(moduleRecordPath(id))) {
    await storage.delete(moduleRecordPath(id));
  }
  // A built-in this pack switched on goes off with it, unless another
  // installed pack needs it: that pack then owns switching it off.
  if (released.isNotEmpty) {
    final required = <String, Set<String>>{};
    try {
      for (final entry in await storage.list(path: '_system/modules')) {
        if (entry.isDirectory || !entry.path.endsWith('.json')) continue;
        final other = entry.path.split('/').last.replaceFirst('.json', '');
        required[other] = _builtinsIn(
          jsonDecode(await storage.readText(entry.path)),
          'requires',
        );
      }
    } on Object {
      // What the other packs need is not known: the built-ins stay on.
      return ModuleInstallResult(written: written, skipped: skipped);
    }
    final handedOver = <String>{};
    for (final MapEntry(key: other, value: wants) in required.entries) {
      final needs = wants.intersection(released).difference(handedOver);
      if (needs.isEmpty) continue;
      final path = moduleRecordPath(other);
      final record = Map<String, dynamic>.from(
        jsonDecode(await storage.readText(path)) as Map,
      );
      record['turnedOn'] = {
        ...?(record['turnedOn'] as List?)?.whereType<String>(),
        ...needs,
      }.toList();
      record['priorChoices'] = {
        ...?(record['priorChoices'] as Map?),
        for (final builtin in needs) builtin: priorChoices[builtin],
      };
      await storage.writeText(path, jsonEncode(record));
      handedOver.addAll(needs);
    }
    for (final builtin in released.difference(handedOver)) {
      if ((await readExtensionChoices(storage))[builtin] == true) {
        await writeExtensionChoice(storage, builtin, priorChoices[builtin] as bool?);
      }
    }
  }
  return ModuleInstallResult(written: written, skipped: skipped);
}

List<AiPieceChange> _aiChanges(Object? record) => [
  if (record is Map && record['aiSettings'] is List)
    for (final c in record['aiSettings'] as List) ?AiPieceChange.fromJson(c),
];

/// Built-ins in pack [id]'s record: `turnedOn` (what its install switched
/// on) or `requires` (what it needs).
Future<Set<String>> _requiredBuiltins(
  VaultStorage storage,
  String id,
  String field,
) async {
  try {
    return _builtinsIn(
      jsonDecode(await storage.readText(moduleRecordPath(id))),
      field,
    );
  } catch (_) {
    return const {};
  }
}

Set<String> _builtinsIn(Object? record, String field) {
  var ids = record is Map ? record[field] : null;
  if (ids is Map) ids = ids['builtin'];
  return {
    if (ids is List)
      for (final id in ids)
        if (id is String && optionalBuiltInExtensions.containsKey(id)) id,
  };
}

/// [source] with the due dates of its open tasks [days] later.
String _shiftDues(String source, int days) {
  var next = source;
  for (final call in locateTypstCalls(
    source,
    names: const {'tylog.task'},
  ).reversed) {
    final status = taskField(call.source, 'status');
    if (status == 'done' || status == 'cancelled') continue;
    final due = taskField(call.source, 'due');
    if (due == null || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(due)) {
      continue;
    }
    final date = DateTime.tryParse(due);
    if (date == null || _iso(date) != due) continue;
    final shifted = _iso(DateTime.utc(date.year, date.month, date.day + days));
    // Probe candidates through the scanner to avoid strings/comments/nested fields.
    for (final match in RegExp('"$due"').allMatches(call.source)) {
      final probe = call.source.replaceRange(match.start, match.end, '"_due_"');
      if (taskField(probe, 'due') != '_due_') continue;
      next = next.replaceRange(
        call.start + match.start,
        call.start + match.end,
        '"$shifted"',
      );
      break;
    }
  }
  return next;
}

/// Shifts open-task due dates in owned notes, including user-edited notes.
/// Only date literals change; an unedited note's new bytes become its recorded
/// version, an edited note stays marked edited.
Future<ModuleInstallResult> rescheduleModule(
  VaultStorage storage,
  String id,
  DateTime newStart,
  DateTime oldStart,
) => inWriteTurn(
  storage,
  moduleRecordPath(id),
  () => _reschedule(storage, id, newStart, oldStart),
);

Future<ModuleInstallResult> _reschedule(
  VaultStorage storage,
  String id,
  DateTime newStart,
  DateTime oldStart,
) async {
  final recordPath = moduleRecordPath(id);
  if (!await storage.exists(recordPath)) {
    return const ModuleInstallResult(written: [], skipped: []);
  }
  final record = jsonDecode(await storage.readText(recordPath)) as Map;
  // Moved on another screen or device since the caller looked.
  if (DateTime.tryParse('${record['start']}') case final start?) {
    oldStart = start;
  }
  final owned = (record['files'] as Map).cast<String, String>();
  // A run that was stopped halfway left which start each text belongs to, so
  // that no note is shifted twice.
  final moving = <String, Map<String, String>>{
    if (record['moving'] case final Map notes)
      for (final MapEntry(key: path, value: texts) in notes.entries)
        if (texts is Map) path as String: texts.cast<String, String>(),
  };
  final plan =
      <
        String,
        ({String source, String text, int days, String after, bool pristine})
      >{};
  // The notes are written in this order: one changed by hand after a stop
  // stands where the next one that is known stands.
  var later = oldStart;
  for (final path in owned.keys.toList().reversed) {
    if (!path.startsWith('projects/$id/') ||
        !path.endsWith('.typ') ||
        !await storage.exists(path)) {
      continue;
    }
    final source = await storage.readText(path);
    final before = await storage.hash(path);
    final texts = moving[path] ?? const {};
    final from = DateTime.tryParse(texts[before] ?? '') ?? later;
    later = from;
    final days = DateTime.utc(
      newStart.year,
      newStart.month,
      newStart.day,
    ).difference(DateTime.utc(from.year, from.month, from.day)).inDays;
    final next = _shiftDues(source, days);
    final after = next == source
        ? before
        : sha256.convert(utf8.encode(next)).toString();
    plan[path] = (
      source: source,
      text: next,
      days: days,
      after: after,
      // A user-edited note stays "edited" in the record, so uninstall keeps it.
      pristine:
          before == owned[path] ||
          (texts.containsKey(before) && texts.containsKey(owned[path])),
    );
    if (after != before) {
      moving[path] = {...texts, before: _iso(from), after: _iso(newStart)};
    }
  }
  final written = [
    for (final path in plan.keys.toList().reversed)
      if (moving[path]?[plan[path]!.after] == _iso(newStart) &&
          await storage.hash(path) != plan[path]!.after)
        path,
  ];
  if (written.isNotEmpty) {
    record['moving'] = moving;
    await storage.writeText(recordPath, jsonEncode(record));
  }
  final changed = <String>{};
  for (final path in written) {
    final note = plan[path]!;
    // The other notes took their time: a sync or an open page can have changed
    // this one since it was read.
    await inWriteTurn(storage, path, () async {
      final now = await storage.exists(path)
          ? await storage.readText(path)
          : null;
      if (now != note.source) changed.add(path);
      if (now == null) return;
      await storage.writeText(
        path,
        now == note.source ? note.text : _shiftDues(now, note.days),
      );
    });
  }
  for (final MapEntry(key: path, value: note) in plan.entries) {
    if (note.pristine && !changed.contains(path)) owned[path] = note.after;
  }
  record
    ..remove('moving')
    ..['start'] = _iso(newStart);
  await storage.writeText(recordPath, jsonEncode(record));
  return ModuleInstallResult(written: written, skipped: []);
}

class ModuleProgress {
  const ModuleProgress({
    required this.total,
    required this.done,
    required this.scores,
  });

  final int total;
  final int done;
  final List<({String path, String score})> scores;
}

/// Reads current progress from all notes under the module's project directory.
Future<ModuleProgress> moduleProgress(VaultStorage storage, String id) async {
  var total = 0;
  var done = 0;
  final scores = <({String path, String score})>[];
  // Owned files from the install record: a recursive vault listing is far
  // too slow on a large SAF vault.
  final Map<String, String> owned;
  try {
    owned = await _readRecord(storage, id);
  } on FormatException {
    // One damaged record must not hide the other packs.
    return const ModuleProgress(total: 0, done: 0, scores: []);
  }
  for (final path in owned.keys) {
    if (!path.startsWith('projects/$id/') ||
        !path.endsWith('.typ') ||
        !await storage.exists(path)) {
      continue;
    }
    final source = await storage.readText(path);
    for (final call in locateTypstCalls(source, names: const {'tylog.task'})) {
      total++;
      if (taskField(call.source, 'status') == 'done') done++;
    }
    for (final match in RegExp(
      r'^\s*score::[ \t]*(\d+[ \t]*/[ \t]*\d+)[ \t]*$',
      multiLine: true,
    ).allMatches(source)) {
      scores.add((path: path, score: match[1]!));
    }
  }
  return ModuleProgress(total: total, done: done, scores: scores);
}

/// Changes the record at [path] in one turn. Nothing is written when [change]
/// says false; the answer is what it said.
Future<bool> changeModuleRecord(
  VaultStorage storage,
  String path,
  bool Function(Map<String, dynamic> record) change,
) => inWriteTurn(storage, path, () async {
  final record = Map<String, dynamic>.from(
    jsonDecode(await storage.readText(path)) as Map,
  );
  if (!change(record)) return false;
  await storage.writeText(path, jsonEncode(record));
  return true;
});
