import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import 'age.dart';
import 'board.dart' show boardPath;
import 'extension_settings.dart'
    show inferExtensions, optionalBuiltInExtensions, writeExtensionChoice;
import 'models.dart';
import 'ontology.dart' show ontologyDir;
import 'pictures.dart';
import 'scanner.dart'
    show
        locateTypstCalls,
        noteHeaderEnd,
        notePropertyKeys,
        parsePropertyLine,
        removeNoteProperty,
        replaceNoteProperty;
import 'shown_typst.dart';
import 'storage.dart';
import 'values.dart' show escapeMarkup, unescapeTypstString;

/// Shares: vault content other people open in Anthorum (docs/sharing.md).
///
/// The owner keeps a [ShareRecord] at `_system/shares/<id>.json`;
/// [buildSharePackage] reads the vault (never writes it) and returns a
/// `.anthorumshare` ZIP; [parseSharePackage] validates one on the recipient side
/// and [installShare] writes it into a shared space.

const sharesDir = '_system/shares';
const shareOwnerPath = '$sharesDir/owner.json';
const shareSpaceRecordPath = '_system/share.json';

/// What updates that were stopped may have written: path to content hashes.
const _shareUnfinishedPath = '.anthorum/share-unfinished.json';

/// Notes the recipient writes in a shared space; updates never touch them.
const shareOwnNotesDir = 'mine';

final _shareIdPattern = RegExp(r'^[a-z0-9][a-z0-9-]{0,63}$');

bool isValidShareId(String id) => _shareIdPattern.hasMatch(id);

String shareRecordPath(String id) => '$sharesDir/$id.json';

const shareDeliveries = {'file', 'p2p', 'nextcloud', 'github'};
const shareSyncTimings = {'wifi-charging', 'wifi', 'live', 'manual'};

class ShareSelect {
  const ShareSelect({
    this.tags = const [],
    this.kinds = const [],
    this.idPrefixes = const [],
    this.paths = const [],
  });

  final List<String> tags, kinds, idPrefixes, paths;

  bool get isEmpty =>
      tags.isEmpty && kinds.isEmpty && idPrefixes.isEmpty && paths.isEmpty;

  bool matches(NoteRef note) =>
      note.tags.any(tags.contains) ||
      kinds.contains(note.kind) ||
      idPrefixes.any(note.id.startsWith) ||
      paths.any(note.path.startsWith);

  factory ShareSelect.fromJson(Object? json) {
    final map = json is Map ? json : const {};
    return ShareSelect(
      tags: _strings(map['tags']),
      kinds: _strings(map['kinds']),
      idPrefixes: _strings(map['idPrefixes']),
      paths: _strings(map['paths']),
    );
  }

  Map<String, Object?> toJson() => {
    'tags': tags,
    'kinds': kinds,
    'idPrefixes': idPrefixes,
    'paths': paths,
  };
}

List<String> _strings(Object? raw) => [
  if (raw is List)
    for (final item in raw)
      if (item is String && item.isNotEmpty) item,
];

class ShareRecord {
  const ShareRecord({
    required this.id,
    required this.name,
    this.from = '',
    this.select = const ShareSelect(),
    this.boards = const [],
    this.ontologies = const [],
    this.dropFields = const [],
    this.living = 'full',
    this.password = true,
    this.deliveries = const ['file'],
    this.sync = 'wifi-charging',
    this.version = 0,
    this.builtAt,
    this.extra = const {},
  });

  final String id, name, living, sync;

  /// The owner's name as recipients see it ("Shared by …").
  final String from;
  final ShareSelect select;
  final List<String> boards, ontologies, dropFields, deliveries;
  final bool password;
  final int version;
  final String? builtAt;

  /// Unknown keys, kept through read and write.
  final Map<String, Object?> extra;

  bool get limitsLiving => living == 'limited';

  /// The default `living` for a new share: family selections send everything
  /// to the close family; anything else starts limited.
  static String defaultLiving(ShareSelect select) =>
      select.tags.any((t) => t.startsWith('family')) ||
          select.idPrefixes.any((p) => p.startsWith('family'))
      ? 'full'
      : 'limited';

  static const _known = {
    'schema',
    'id',
    'name',
    'from',
    'select',
    'boards',
    'ontologies',
    'fields',
    'living',
    'password',
    'deliveries',
    'sync',
    'version',
    'builtAt',
  };

  /// Throws [FormatException] for a record Anthorum cannot build.
  factory ShareRecord.fromJson(Map<String, Object?> json) {
    if (json['schema'] != 1) {
      throw const FormatException('Unsupported share schema');
    }
    final id = json['id'];
    if (id is! String || !isValidShareId(id)) {
      throw const FormatException('Share id must match [a-z0-9-]');
    }
    final living = json['living'] ?? 'full';
    if (living != 'full' && living != 'limited') {
      throw const FormatException('living must be full or limited');
    }
    final sync = json['sync'] ?? 'wifi-charging';
    if (!shareSyncTimings.contains(sync)) {
      throw FormatException('Unknown sync timing: $sync');
    }
    final deliveries = _strings(json['deliveries'] ?? ['file']);
    final unknown = deliveries.where((d) => !shareDeliveries.contains(d));
    if (unknown.isNotEmpty) {
      throw FormatException('Unknown delivery: ${unknown.first}');
    }
    final fields = json['fields'];
    final version = json['version'] ?? 0;
    if (version is! int || version < 0) {
      throw const FormatException('version must be a whole number');
    }
    return ShareRecord(
      id: id,
      name: (json['name'] as String?) ?? id,
      from: (json['from'] as String?) ?? '',
      select: ShareSelect.fromJson(json['select']),
      boards: _strings(json['boards']),
      ontologies: _strings(json['ontologies']),
      dropFields: _strings(fields is Map ? fields['drop'] : null),
      living: living as String,
      password: json['password'] != false,
      deliveries: deliveries,
      sync: sync as String,
      version: version,
      builtAt: json['builtAt'] as String?,
      extra: {
        for (final e in json.entries)
          if (!_known.contains(e.key)) e.key: e.value,
      },
    );
  }

  Map<String, Object?> toJson() => {
    'schema': 1,
    'id': id,
    'name': name,
    if (from.isNotEmpty) 'from': from,
    'select': select.toJson(),
    'boards': boards,
    'ontologies': ontologies,
    'fields': {'drop': dropFields},
    'living': living,
    'password': password,
    'deliveries': deliveries,
    'sync': sync,
    'version': version,
    if (builtAt != null) 'builtAt': builtAt,
    ...extra,
  };

  ShareRecord copyWith({
    String? name,
    String? from,
    ShareSelect? select,
    String? living,
    bool? password,
    int? version,
    String? builtAt,
  }) => ShareRecord(
    id: id,
    name: name ?? this.name,
    from: from ?? this.from,
    select: select ?? this.select,
    boards: boards,
    ontologies: ontologies,
    dropFields: dropFields,
    living: living ?? this.living,
    password: password ?? this.password,
    deliveries: deliveries,
    sync: sync,
    version: version ?? this.version,
    builtAt: builtAt ?? this.builtAt,
    extra: extra,
  );
}

Future<List<ShareRecord>> listShareRecords(VaultStorage storage) async {
  if (!await storage.exists(sharesDir)) return const [];
  final records = <ShareRecord>[];
  for (final entry in await storage.list(path: sharesDir)) {
    if (entry.isDirectory ||
        !entry.path.endsWith('.json') ||
        entry.path == shareOwnerPath) {
      continue;
    }
    try {
      final json = jsonDecode(await storage.readText(entry.path));
      if (json is Map<String, Object?>) {
        records.add(ShareRecord.fromJson(json));
      }
    } on FormatException {
      // A broken record is skipped, not fatal: the others still list.
    }
  }
  records.sort((a, b) => a.name.compareTo(b.name));
  return records;
}

Future<void> writeShareRecord(VaultStorage storage, ShareRecord record) async {
  await storage.createDirectory(sharesDir);
  await storage.writeText(
    shareRecordPath(record.id),
    const JsonEncoder.withIndent('  ').convert(record.toJson()),
  );
}

/// The random id that tells recipients two packages come from the same
/// owner vault; created on first use.
///
/// [save] false (a dry run) leaves a new id out of the vault.
Future<String> ensureShareOwnerId(
  VaultStorage storage, {
  Random? random,
  bool save = true,
}) async {
  if (await storage.exists(shareOwnerPath)) {
    final json = jsonDecode(await storage.readText(shareOwnerPath));
    final id = json is Map ? json['ownerId'] : null;
    if (id is String && RegExp(r'^[0-9a-f]{32}$').hasMatch(id)) return id;
  }
  final rng = random ?? Random.secure();
  final id = [
    for (var i = 0; i < 16; i++)
      rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
  if (!save) return id;
  await storage.createDirectory(sharesDir);
  await storage.writeText(shareOwnerPath, jsonEncode({'ownerId': id}));
  return id;
}

/// What a share would send, before any bytes are read.
class SharePlan {
  const SharePlan({
    required this.notes,
    required this.assetPaths,
    required this.boardPaths,
    required this.ontologyPaths,
    required this.missing,
    required this.limitedPeople,
  });

  final List<NoteRef> notes; // sorted by path
  final List<String> assetPaths, boardPaths, ontologyPaths;

  /// Boards or ontologies the record names that the vault does not have.
  final List<String> missing;

  /// Paths of living people reduced to name, birth year and family links.
  final List<String> limitedPeople;

  List<String> get notePaths => [for (final n in notes) n.path];
  SharePlan withAssets(List<String> assetPaths) => SharePlan(
    notes: notes,
    assetPaths: assetPaths,
    boardPaths: boardPaths,
    ontologyPaths: ontologyPaths,
    missing: missing,
    limitedPeople: limitedPeople,
  );

  int get fileCount =>
      notes.length +
      assetPaths.length +
      boardPaths.length +
      ontologyPaths.length;
}

bool _isPerson(NoteRef note) => note.kind == 'person';

bool _isLiving(NoteRef note) {
  final died = note.properties['died'];
  return _isPerson(note) && (died == null || '$died'.trim().isEmpty);
}

/// The files under `assets/` that each of [notes] uses, by note path.
Map<String, Set<String>> _noteAssets(VaultIndex index, List<NoteRef> notes) {
  final used = {
    for (final note in notes)
      note.path: {
        for (final a in note.attachments)
          if (a.path.startsWith('assets/') && isSafeVaultPath(a.path)) a.path,
        ...picturePaths(note.properties[picturesField]),
      },
  };
  for (final task in index.tasks) {
    used[task.notePath]?.addAll(taskPictures(task));
  }
  return used;
}

Future<SharePlan> planShare(
  VaultStorage storage,
  VaultIndex index,
  ShareRecord record,
) async {
  final notes = record.select.isEmpty
      ? <NoteRef>[]
      : (index.notes.where(record.select.matches).toList()
          ..sort((a, b) => a.path.compareTo(b.path)));
  final assets = {
    for (final used in _noteAssets(index, notes).values) ...used,
  }.toList()..sort();
  final missing = <String>[];
  final boards = <String>[];
  for (final id in record.boards) {
    final path = boardPath(id);
    if (await storage.exists(path)) {
      boards.add(path);
    } else {
      missing.add(path);
    }
  }
  final ontologies = <String>[];
  for (final id in record.ontologies) {
    final path = '$ontologyDir/$id.json';
    if (await storage.exists(path)) {
      ontologies.add(path);
    } else {
      missing.add(path);
    }
  }
  return SharePlan(
    notes: notes,
    assetPaths: assets,
    boardPaths: boards,
    ontologyPaths: ontologies,
    missing: missing,
    limitedPeople: record.limitsLiving
        ? [
            for (final n in notes)
              if (_isLiving(n)) n.path,
          ]
        : const [],
  );
}

/// A warning the preview shows; never a block.
enum ShareWarning {
  /// Person or family notes leave without a password.
  personNotesWithoutPassword,

  /// Person or family notes go to GitHub, a public place.
  personNotesToGithub,

  /// The selection matched nothing.
  empty,

  /// A board or ontology the record names is missing.
  missingParts,
}

List<ShareWarning> shareWarnings(ShareRecord record, SharePlan plan) {
  final personal = plan.notes.any(
    (n) => _isPerson(n) || n.tags.any((t) => t.startsWith('family')),
  );
  return [
    if (plan.notes.isEmpty) ShareWarning.empty,
    if (plan.missing.isNotEmpty) ShareWarning.missingParts,
    if (personal && !record.password) ShareWarning.personNotesWithoutPassword,
    if (personal && record.deliveries.contains('github'))
      ShareWarning.personNotesToGithub,
  ];
}

class SharePackage {
  const SharePackage({
    required this.zip,
    required this.manifest,
    required this.plan,
    required this.cutLinks,
    required this.droppedFields,
    required this.droppedBoardCards,
    required this.warnings,
  });

  /// The `.anthorumshare` bytes (unencrypted ZIP).
  final Uint8List zip;
  final Map<String, Object?> manifest;
  final SharePlan plan;

  /// `<note path> -> <target>` for each link turned into its label.
  final List<String> cutLinks;

  /// Header properties removed, counted per key.
  final Map<String, int> droppedFields;

  /// Board cards left out because their note is not shared.
  final int droppedBoardCards;
  final List<ShareWarning> warnings;
}

final _firstString = RegExp(r'^#[\w.-]+\s*\(\s*"((?:\\.|[^"\\])*)"');

String? _callLabel(String callSource) {
  final close = callSource.lastIndexOf(']');
  final open = callSource.indexOf(')[');
  if (open < 0 || close <= open) return null;
  return callSource.substring(open + 2, close);
}

/// Properties a limited living person keeps.
const _limitedKeep = {
  'parents',
  'adoptive_parents',
  'spouse',
  'partners',
  'born',
};

/// [value] with every date outside a link cut to its year.
Object? _yearsOnly(Object? value) => switch (value) {
  final String s => s.splitMapJoin(
    RegExp(r'\[\[[^\]]*\]\]'),
    onNonMatch: (words) => words.replaceAllMapped(
      RegExp(r'\b(\d{4})-\d{2}(?:-\d{2})?\b'),
      (m) => m[1]!,
    ),
  ),
  final List<Object?> list => [for (final item in list) _yearsOnly(item)],
  final Map<Object?, Object?> map => {
    for (final e in map.entries) '${e.key}': _yearsOnly(e.value),
  },
  _ => value,
};

/// A field's name as a share compares it: case, space, `-` and `_` do not
/// tell two fields apart.
String _fieldName(String key) =>
    key.trim().toLowerCase().replaceAll(RegExp(r'[\s_-]+'), '_');

/// [text] without the body's `key:: value` lines and the header's properties
/// of the field [key]: both are the same field. Lines anywhere in the body go,
/// also those below the page's first run that the index does not read.
String _removeField(String text, String key) {
  final wanted = _fieldName(key);
  final start = noteHeaderEnd(text);
  final lines = text.substring(start ?? 0).split('\n');
  final kept = [
    for (final line in lines)
      if (_fieldName(parsePropertyLine(line)?.key ?? '') != wanted) line,
  ];
  if (kept.length != lines.length) {
    text = '${text.substring(0, start ?? 0)}${kept.join('\n')}';
  }
  if (start != null) {
    for (final own in notePropertyKeys(text)) {
      if (_fieldName(own) == wanted) text = removeNoteProperty(text, own);
    }
  }
  return text;
}

/// Whether [text] still names [path], also as `/assets/…` or `../assets/…`,
/// and not just a longer path that starts or ends with it.
bool _names(String text, String path) {
  final written = path.replaceAllMapped(RegExp(r'["\\]'), (m) => '\\${m[0]}');
  return RegExp(
    '(?<![\\w-]|[\\w-]/)(?:${RegExp.escape(path)}|${RegExp.escape(written)})'
    r'(?![\w/-]|\.\w)',
  ).hasMatch(text);
}

/// The vault file an `image` call in the note at [notePath] opens: a leading
/// `/` is the vault root, anything else starts at the note's folder. Null when
/// it is not under `assets/`.
String? _imagePath(String written, String notePath) {
  final parts = written.startsWith('/')
      ? <String>[]
      : (notePath.split('/')..removeLast());
  for (final part in written.split('/')) {
    if (part == '..') {
      if (parts.isEmpty) return null;
      parts.removeLast();
    } else if (part.isNotEmpty && part != '.') {
      parts.add(part);
    }
  }
  final path = parts.join('/');
  return path.startsWith('assets/') && isSafeVaultPath(path) ? path : null;
}

/// Builds the package. [builtAt] becomes the manifest time and every ZIP
/// entry's time, so equal input gives equal bytes.
Future<SharePackage> buildSharePackage(
  VaultStorage storage,
  VaultIndex index,
  ShareRecord record, {
  required String ownerId,
  required String ownerName,
  required DateTime builtAt,
  int? version,
}) async {
  final wanted = await planShare(storage, index, record);
  final shared = {for (final n in wanted.notes) n.id: n};
  final sharedPaths = wanted.notePaths.toSet();
  final byId = {for (final n in index.notes) n.id: n};
  final byPath = {for (final n in index.notes) n.path: n};
  final limited = wanted.limitedPeople.toSet();
  final files = <String, List<int>>{};
  final noteAssets = _noteAssets(index, wanted.notes);
  final assets = <String>{};
  final cut = <String>[];
  final dropped = <String, int>{};
  final drop = {for (final key in record.dropFields) _fieldName(key)};

  for (final note in wanted.notes) {
    var text = await storage.readText(note.path);
    // First, so that the links below are still cut out of these fields.
    if (limited.contains(note.path)) {
      for (final key in const ['adoptive_parents', 'partners']) {
        final value = note.properties[key];
        if (value == null || drop.contains(_fieldName(key))) continue;
        final years = _yearsOnly(value);
        if ('$years' != '$value') text = replaceNoteProperty(text, key, years);
      }
    }
    // Links to notes outside the share become their label text.
    final links = <String>[];
    for (final call in locateTypstCalls(
      text,
      names: const {'tylog.ref-note', 'tylog.link'},
    ).reversed) {
      final m = _firstString.firstMatch(call.source);
      if (m == null) continue;
      final target = unescapeTypstString(m.group(1)!);
      final inside = call.name == 'tylog.ref-note'
          ? shared.containsKey(target) || sharedPaths.contains(target)
          : sharedPaths.contains(target) ||
                sharedPaths.contains('notes/$target') ||
                sharedPaths.contains('projects/$target');
      if (inside) continue;
      final label =
          _callLabel(call.source) ??
          escapeMarkup((byId[target] ?? byPath[target])?.title ?? target);
      text = text.replaceRange(call.start, call.end, label);
      links.add('${note.path} -> $target');
    }
    cut.addAll(links.reversed);
    for (final key in record.dropFields) {
      final before = text;
      text = _removeField(text, key);
      if (text != before) dropped[key] = (dropped[key] ?? 0) + 1;
    }
    if (limited.contains(note.path)) {
      for (final key in note.properties.keys) {
        if (_limitedKeep.contains(key) || drop.contains(_fieldName(key))) {
          continue;
        }
        text = removeNoteProperty(text, key);
        dropped[key] = (dropped[key] ?? 0) + 1;
      }
      final born = note.properties['born'];
      final year = born == null
          ? null
          : RegExp(r'\d{4}').firstMatch('$born')?[0];
      if (born != null && !drop.contains('born')) {
        text = year == null
            ? removeNoteProperty(text, 'born')
            : replaceNoteProperty(text, 'born', year);
      }
      final end = noteHeaderEnd(text);
      if (end != null) text = '${text.substring(0, end)}\n';
    }
    files[note.path] = utf8.encode(text);
    // Only what the sent text still uses: a photo of a removed field or body
    // must not travel without it.
    final shown = shownTypst(text);
    assets.addAll(
      noteAssets[note.path]!.where((path) => _names(shown.text, path)),
    );
    for (final written in shown.images) {
      final path = _imagePath(written, note.path);
      if (path != null && await storage.exists(path)) assets.add(path);
    }
  }
  final plan = wanted.withAssets(assets.toList()..sort());

  var droppedCards = 0;
  for (final path in plan.boardPaths) {
    final json = jsonDecode(await storage.readText(path));
    if (json is! Map<String, Object?>) {
      throw FormatException('Board must be a JSON object: $path');
    }
    bool keep(Object? card) {
      final ref = card is Map ? card['ref'] : null;
      if (ref is! String || ref.isEmpty) return true;
      return shared.containsKey(ref) || sharedPaths.contains(ref);
    }

    final allCards = json['cards'] is List ? json['cards'] as List : const [];
    final cards = allCards.where(keep).toList();
    droppedCards += allCards.length - cards.length;
    final ids = {
      for (final c in cards)
        if (c is Map) c['id'],
    };
    final edges = [
      for (final e in json['edges'] is List ? json['edges'] as List : const [])
        if (e is Map && ids.contains(e['from']) && ids.contains(e['to'])) e,
    ];
    files[path] = utf8.encode(
      const JsonEncoder.withIndent('  ').convert({
        ...json,
        if (json.containsKey('cards')) 'cards': cards,
        if (json.containsKey('edges')) 'edges': edges,
      }),
    );
  }
  for (final path in plan.ontologyPaths) {
    files[path] = await storage.readBytes(path);
  }
  for (final path in plan.assetPaths) {
    files[path] = await storage.readBytes(path);
  }

  final paths = files.keys.toList()..sort();
  final when = builtAt.toUtc().toIso8601String();
  final requires = inferExtensions(
    notes: [
      for (final note in plan.notes)
        (kind: note.kind, path: note.path, properties: note.properties.keys),
    ],
    hasAiSettings: false,
    hasMounts: false,
  ).toList()..sort();
  final manifest = <String, Object?>{
    'schema': 2,
    'kind': 'share',
    'id': record.id,
    'name': record.name,
    'version': version ?? record.version + 1,
    'owner': ownerName,
    'ownerId': ownerId,
    'mode': 'read-only',
    'builtAt': when,
    // A share of one note opens on it, not on an empty journal.
    if (plan.boardPaths.isNotEmpty)
      'open': plan.boardPaths.first
    else if (plan.notes.length == 1)
      'open': plan.notes.single.path,
    // The extensions a recipient needs to see it (CX.6): a family tree
    // share asks for Family tree.
    if (requires.isNotEmpty) 'requires': {'builtin': requires},
    'files': [
      for (final path in paths)
        {'path': path, 'sha256': sha256.convert(files[path]!).toString()},
    ],
  };
  final manifestBytes = utf8.encode(
    const JsonEncoder.withIndent('  ').convert(manifest),
  );
  final archive = Archive()
    ..addFile(
      ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
    );
  for (final path in paths) {
    archive.addFile(ArchiveFile(path, files[path]!.length, files[path]!));
  }
  final zip = ZipEncoder().encodeBytes(archive, modified: builtAt.toUtc());
  return SharePackage(
    zip: Uint8List.fromList(zip),
    manifest: manifest,
    plan: plan,
    cutLinks: cut,
    droppedFields: dropped,
    droppedBoardCards: droppedCards,
    warnings: shareWarnings(record, plan),
  );
}

/// A validated `.anthorumshare` (unencrypted).
class SharePackageContents {
  const SharePackageContents({
    required this.id,
    required this.name,
    required this.version,
    required this.owner,
    required this.ownerId,
    required this.builtAt,
    required this.files,
    this.open,
    this.requiresBuiltin = const [],
  });

  final String id, name, owner, ownerId, builtAt;

  /// First-party extensions the share asks for (`requires.builtin`).
  final List<String> requiresBuiltin;
  final int version;
  final String? open;

  /// Vault path -> bytes, hash-verified. `view/` snapshot files excluded.
  final Map<String, Uint8List> files;

  /// The shared space's folder name.
  String get spaceName => '$ownerId-$id';
}

bool _shareInstallable(String path) =>
    isSafeVaultPath(path) &&
    !path.startsWith('$shareOwnNotesDir/') &&
    !path.startsWith('.anthorum/') &&
    !path.startsWith('.tylog/') &&
    !path.startsWith('_index/') &&
    (!path.startsWith('_system/') || path.startsWith('$ontologyDir/'));

/// Reads a `.anthorumshare` ZIP. Throws [FormatException].
SharePackageContents parseSharePackage(Uint8List zip) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(zip);
  } catch (e) {
    throw const FormatException('Not a share package');
  }
  final entries = <String, Uint8List>{
    for (final f in archive.files)
      if (f.isFile) f.name: f.content,
  };
  final raw = entries['manifest.json'];
  if (raw == null) throw const FormatException('manifest.json is missing');
  final Object? m;
  try {
    m = jsonDecode(utf8.decode(raw));
  } on FormatException {
    throw const FormatException('manifest.json is not valid JSON');
  }
  if (m is! Map || m['schema'] != 2 || m['kind'] != 'share') {
    throw const FormatException('Not a share package');
  }
  final id = m['id'];
  if (id is! String || !isValidShareId(id)) {
    throw const FormatException('Share id must match [a-z0-9-]');
  }
  final ownerId = m['ownerId'];
  if (ownerId is! String || !RegExp(r'^[0-9a-f]{32}$').hasMatch(ownerId)) {
    throw const FormatException('ownerId is missing');
  }
  final version = m['version'];
  if (version is! int || version < 1) {
    throw const FormatException('version must be a whole number');
  }
  if (m['mode'] != 'read-only') {
    throw FormatException('Unsupported share mode: ${m['mode']}');
  }
  final listed = m['files'];
  if (listed is! List) throw const FormatException('files must be a list');
  final files = <String, Uint8List>{};
  final seen = <String>{};
  for (final entry in listed) {
    if (entry is! Map ||
        entry['path'] is! String ||
        entry['sha256'] is! String) {
      throw const FormatException('Each file needs path and sha256');
    }
    final path = entry['path'] as String;
    final isView = path.startsWith('view/') && isSafeVaultPath(path);
    if (!isView && !_shareInstallable(path)) {
      throw FormatException('Unsafe or unsupported share path: $path');
    }
    final bytes = entries[path];
    if (bytes == null) throw FormatException('Listed file missing: $path');
    if (sha256.convert(bytes).toString() != entry['sha256']) {
      throw FormatException('Hash mismatch: $path');
    }
    seen.add(path);
    if (!isView) files[path] = bytes;
  }
  final unlisted = entries.keys.where(
    (k) => k != 'manifest.json' && !seen.contains(k),
  );
  if (unlisted.isNotEmpty) {
    throw FormatException('Unlisted file in share: ${unlisted.first}');
  }
  final open = m['open'];
  final requires = m['requires'];
  final builtin = requires is Map ? requires['builtin'] : null;
  return SharePackageContents(
    requiresBuiltin: [
      // Unknown ids are skipped: a newer app's extension is not an error.
      if (builtin is List)
        for (final id in builtin)
          if (id is String && optionalBuiltInExtensions.containsKey(id)) id,
    ],
    id: id,
    name: (m['name'] as String?) ?? id,
    version: version,
    owner: (m['owner'] as String?) ?? '',
    ownerId: ownerId,
    builtAt: (m['builtAt'] as String?) ?? '',
    files: files,
    open: open is String && files.containsKey(open) ? open : null,
  );
}

class ShareInstallResult {
  const ShareInstallResult({
    required this.written,
    required this.removed,
    required this.keptEdited,
    required this.previousVersion,
  });

  final List<String> written, removed;

  /// Files the package changed or dropped that differed from the installed
  /// bytes; left as they are.
  final List<String> keptEdited;
  final int? previousVersion;
}

/// The shared space's own record of what it holds.
class ShareSpaceRecord {
  const ShareSpaceRecord({
    required this.id,
    required this.name,
    required this.owner,
    required this.ownerId,
    required this.version,
    required this.builtAt,
    required this.files,
    this.open,
  });

  final String id, name, owner, ownerId, builtAt;
  final int version;
  final String? open;
  final Map<String, String> files; // path -> sha256 of installed bytes

  Map<String, Object?> toJson() => {
    'schema': 1,
    'id': id,
    'name': name,
    'owner': owner,
    'ownerId': ownerId,
    'version': version,
    'builtAt': builtAt,
    if (open != null) 'open': open,
    'readOnly': true,
    'files': files,
  };

  static ShareSpaceRecord? fromJson(Object? json) {
    if (json is! Map || json['schema'] != 1) return null;
    final files = json['files'];
    return ShareSpaceRecord(
      id: '${json['id']}',
      name: '${json['name'] ?? json['id']}',
      owner: '${json['owner'] ?? ''}',
      ownerId: '${json['ownerId'] ?? ''}',
      version: json['version'] is int ? json['version'] as int : 0,
      builtAt: '${json['builtAt'] ?? ''}',
      open: json['open'] as String?,
      files: {
        if (files is Map)
          for (final e in files.entries)
            if (e.value is String) '${e.key}': e.value as String,
      },
    );
  }
}

Future<ShareSpaceRecord?> readShareSpace(VaultStorage storage) async {
  if (!await storage.exists(shareSpaceRecordPath)) return null;
  try {
    return ShareSpaceRecord.fromJson(
      jsonDecode(await storage.readText(shareSpaceRecordPath)),
    );
  } on FormatException {
    return null;
  }
}

/// True when [path] in a shared space belongs to the owner's package: the
/// editor keeps it read-only. The recipient's own notes live in `mine/`.
bool isSharedPath(ShareSpaceRecord space, String path) =>
    space.files.containsKey(path);

/// Writes [contents] into [space], a vault used only for this share.
///
/// A newer version replaces files still byte-identical to what was installed,
/// adds new ones and removes files the owner dropped; a file someone changed
/// is kept and listed in [ShareInstallResult.keptEdited]. `mine/` is never
/// touched. An equal or older version, or another share, throws [StateError].
///
/// What is about to be written is noted first, so a file of an update that was
/// stopped is still the owner's for the next one.
Future<ShareInstallResult> installShare(
  VaultStorage space,
  SharePackageContents contents,
) async {
  final previous = await readShareSpace(space);
  if (previous != null) {
    if (previous.id != contents.id || previous.ownerId != contents.ownerId) {
      throw StateError('This space holds a different share');
    }
    if (contents.version <= previous.version) {
      throw StateError(
        'Version ${contents.version} is not newer than ${previous.version}',
      );
    }
  }
  final old = previous?.files ?? const <String, String>{};
  final installed = <String, String>{};
  final written = <String>[];
  final kept = <String>[];
  final hashes = {
    for (final entry in contents.files.entries)
      entry.key: sha256.convert(entry.value).toString(),
  };
  final unfinished = await _unfinishedShare(space);
  bool owners(String path, String current) =>
      old[path] == current || (unfinished[path]?.contains(current) ?? false);
  await space.createDirectory('.anthorum');
  await space.writeText(
    _shareUnfinishedPath,
    jsonEncode({
      for (final path in {...unfinished.keys, ...hashes.keys})
        path: [
          ...{...?unfinished[path], ?hashes[path]},
        ],
    }),
  );
  for (final entry in contents.files.entries) {
    final path = entry.key;
    final hash = hashes[path]!;
    if (await space.exists(path)) {
      final current = sha256.convert(await space.readBytes(path)).toString();
      if (current == hash) {
        installed[path] = hash;
        continue;
      }
      if (!owners(path, current)) {
        // Changed here, or a file the share never installed: keep it.
        kept.add(path);
        if (old.containsKey(path)) installed[path] = old[path]!;
        continue;
      }
    }
    final slash = path.lastIndexOf('/');
    if (slash > 0) await space.createDirectory(path.substring(0, slash));
    await space.writeBytes(path, entry.value);
    installed[path] = hash;
    written.add(path);
  }
  final removed = <String>[];
  for (final path in {...old.keys, ...unfinished.keys}) {
    if (contents.files.containsKey(path)) continue;
    if (!await space.exists(path)) continue;
    final current = sha256.convert(await space.readBytes(path)).toString();
    if (owners(path, current)) {
      await space.delete(path);
      removed.add(path);
    } else {
      kept.add(path);
    }
  }
  await space.createDirectory('_system');
  await space.createDirectory(shareOwnNotesDir);
  for (final id in contents.requiresBuiltin) {
    await writeExtensionChoice(space, id, true);
  }
  final record = ShareSpaceRecord(
    id: contents.id,
    name: contents.name,
    owner: contents.owner,
    ownerId: contents.ownerId,
    version: contents.version,
    builtAt: contents.builtAt,
    open: contents.open,
    files: Map.fromEntries(
      installed.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
    ),
  );
  await space.writeText(
    shareSpaceRecordPath,
    const JsonEncoder.withIndent('  ').convert(record.toJson()),
  );
  await space.delete(_shareUnfinishedPath);
  return ShareInstallResult(
    written: written..sort(),
    removed: removed..sort(),
    keptEdited: kept..sort(),
    previousVersion: previous?.version,
  );
}

Future<Map<String, List<String>>> _unfinishedShare(VaultStorage space) async {
  if (!await space.exists(_shareUnfinishedPath)) return const {};
  try {
    final json = jsonDecode(await space.readText(_shareUnfinishedPath)) as Map;
    return {
      for (final entry in json.entries)
        entry.key as String: (entry.value as List).cast<String>().toList(),
    };
  } on FormatException {
    return const {};
  }
}

/// Locks a package for paired devices' age [recipients], or with
/// [passphrase] (age allows one or the other). Off the calling isolate, so the
/// app stays usable; not with a [random] of a test, which has to stay here.
Future<Uint8List> lockSharePackage(
  Uint8List zip, {
  List<String> recipients = const [],
  String? passphrase,
  Random? random,
}) {
  if (random != null) {
    return ageEncrypt(
      zip,
      recipients: recipients,
      passphrase: passphrase,
      random: random,
    );
  }
  return Isolate.run(
    () => ageEncrypt(zip, recipients: recipients, passphrase: passphrase),
  );
}

/// Reads a `.anthorumshare` file, unlocking it first when it is an age file.
/// Throws [AgeNoMatch] when the identities or passphrase do not open it.
/// The file comes from someone else, so it may not ask for more memory than a
/// phone has ([ageMaxReceivedScryptLogN]).
Future<SharePackageContents> readShareFile(
  Uint8List bytes, {
  List<AgeIdentity> identities = const [],
  String? passphrase,
}) async => parseSharePackage(
  isAgeFile(bytes)
      ? await Isolate.run(
          () => ageDecrypt(
            bytes,
            identities: identities,
            passphrase: passphrase,
            maxScryptLogN: ageMaxReceivedScryptLogN,
          ),
        )
      : bytes,
);

const _passphraseLetters = 'abcdefghijkmnpqrstuvwxyz'; // no l, o

/// A passphrase easy to read aloud: five groups of four letters (about 90
/// bits), for example `kebu-trax-mipo-dwen-safy`.
String generateSharePassphrase({Random? random}) {
  final rng = random ?? Random.secure();
  return [
    for (var g = 0; g < 5; g++)
      [
        for (var i = 0; i < 4; i++)
          _passphraseLetters[rng.nextInt(_passphraseLetters.length)],
      ].join(),
  ].join('-');
}
