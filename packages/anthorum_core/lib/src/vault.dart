import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'helper_name.dart';
import 'json_pieces.dart';
import 'models.dart';
import 'scanner.dart';
import 'storage.dart';

/// Encodes a [VaultIndex] for its on-disk cache at [AnthorumVaultPaths.index].
///
/// Gzip-wrapped compact JSON: the plain encoding measured 6.7 MB on a real
/// vault and is written on every rebuild and decoded on every open; the same
/// corpus compresses roughly 4:1 (the search index's measured ratio). The
/// path keeps its `.json` name — `_index/` is local and disposable, and
/// [decodeVaultIndexBytes] still reads the old plain format.
Uint8List encodeVaultIndexBytes(VaultIndex index) =>
    Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode(index.toJson()))));

/// [encodeVaultIndexBytes] in short pieces, with the SHA-256 of the bytes: in
/// one piece it held the app's worker for seconds, and a search asked then
/// waited for it. On this isolate, because sending the index to another one
/// copies all of it.
Future<({Uint8List bytes, String digest})> packVaultIndex(
  VaultIndex index,
) async {
  final bytes = ByteCollector();
  final digest = _DigestCollector();
  await writeJsonPieces(
    index.jsonParts,
    gzip.encoder.startChunkedConversion(_Both(bytes, digest)),
  );
  return (bytes: bytes.take(), digest: digest.value);
}

class _Both implements Sink<List<int>> {
  _Both(this.bytes, _DigestCollector digest)
    : hash = sha256.startChunkedConversion(digest);

  final ByteCollector bytes;
  final Sink<List<int>> hash;

  @override
  void add(List<int> data) {
    bytes.add(data);
    hash.add(data);
  }

  @override
  void close() => hash.close();
}

/// Takes the one digest a chunked hash ends with.
class _DigestCollector implements Sink<Digest> {
  late final String value;

  @override
  void add(Digest data) => value = '$data';

  @override
  void close() {}
}

/// Decodes bytes written by [encodeVaultIndexBytes], accepting both the
/// gzip format (magic `1f 8b`) and the plain JSON written by older builds.
VaultIndex decodeVaultIndexBytes(List<int> bytes) {
  final isGzip = bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b;
  final json = utf8.decode(isGzip ? gzip.decode(bytes) : bytes);
  return VaultIndex.fromJson((jsonDecode(json) as Map).cast<String, Object?>());
}

abstract final class AnthorumVaultPaths {
  static const index = '_index/index.json';
  static const searchIndex = '_index/search-index.json.gz';
  static const helper = '_system/tylog.typ';

  /// The same helper under the app's name. Every vault has both, so a note
  /// compiles whichever name it calls.
  static const newHelper = '_system/anthorum.typ';
  static const theme = '_system/theme.typ';
  static const export = '_system/export.typ';
  static const bibliography = '_system/bibliography.yml';
  static const zoteroBib = '_system/zotero.bib';
  static const settings = '$vaultStateDir/settings.json';

  /// Per-device index donors: `<indexDonors>/<deviceId>.json`.
  ///
  /// `_index/` stays local and disposable — its mtime+size fingerprints mean
  /// nothing on another device. A donor is the portable half: the same
  /// [NoteRef] list, keyed by content hash, published so a peer can skip
  /// re-querying Typst for notes this device already inspected. It lives under
  /// `_system/` because that prefix already syncs, and one file per device
  /// means two devices can never write the same path — no conflicts.
  static const indexDonors = '_system/index';

  /// `{"schema": 1, "synonyms": {"ии": "ai", "llms": "llm"}}` — variant tags
  /// folded onto a canonical one when the index is built. Under `_system/` so
  /// it syncs to every device on its own.
  static const tagSynonyms = '_system/tag-synonyms.json';

  static const directories = [
    'daily',
    'notes',
    'projects',
    'articles',
    'screenshots',
    'assets',
    'outputs',
    '_system',
    '_index',
    vaultStateDir,
    '$vaultStateDir/conflicts',
    '_system/templates',
  ];
}

enum VaultStorageKind { empty, validVault, nonVault, incompatibleVault }

class VaultStorageInspection {
  const VaultStorageInspection(this.kind, {this.entryCount = 0});

  final VaultStorageKind kind;
  final int entryCount;
}

/// The vault's hidden, device-local state folder: settings, sync state,
/// conflicts, undo, local history, locks. Never synced (`.sync-exclude.lst`).
const vaultStateDir = '.anthorum';

/// Its name before the rename; [adoptLegacyVaultState] moves it once.
const legacyVaultStateDir = '.tylog';

/// Moves `.tylog/` to `.anthorum/` once per device (docs/app-folders.md).
/// Files already in `.anthorum/` win; the old folder goes when empty.
/// Returns whether anything moved. A read-only or failing storage leaves
/// the old folder as it is, and the next start tries again.
Future<bool> adoptLegacyVaultState(VaultStorage storage) async {
  try {
    if (!await storage.exists(legacyVaultStateDir)) return false;
    if (storage is LocalVaultStorage &&
        !await storage.exists(vaultStateDir) &&
        await storage.renameDirectory(legacyVaultStateDir, vaultStateDir)) {
      return true;
    }
    var moved = false;
    final entries = await storage.list(
      path: legacyVaultStateDir,
      recursive: true,
    );
    for (final entry in entries) {
      if (entry.isDirectory) continue;
      final target =
          '$vaultStateDir${entry.path.substring(legacyVaultStateDir.length)}';
      if (!await storage.exists(target)) {
        await storage.writeBytes(target, await storage.readBytes(entry.path));
        moved = true;
      } else if (await storage.hash(target) != await storage.hash(entry.path)) {
        // The newer folder's file stays the one in use; this one is kept.
        await storage.writeBytes(
          '$vaultStateDir/undo/before-rename/'
          '${entry.path.substring(legacyVaultStateDir.length + 1)}',
          await storage.readBytes(entry.path),
        );
      }
      await storage.delete(entry.path);
    }
    await storage.delete(legacyVaultStateDir);
    return moved;
  } catch (_) {
    return false;
  }
}

/// What [storage] holds. Throws [NewerVaultFormat] for a vault that a newer
/// version converted, before anything is changed.
Future<VaultStorageInspection> inspectVaultStorage(VaultStorage storage) async {
  await storage.checkVaultFormat(fresh: true);
  await adoptLegacyVaultState(storage);
  final entries = (await storage.list())
      .where((entry) => entry.path.split('/').last != '.DS_Store')
      .toList();
  if (!await storage.exists(AnthorumVaultPaths.settings)) {
    return VaultStorageInspection(
      await _onlyStartedVault(storage, entries)
          ? VaultStorageKind.empty
          : VaultStorageKind.nonVault,
      entryCount: entries.length,
    );
  }
  try {
    final settings = jsonDecode(
      await storage.readText(AnthorumVaultPaths.settings),
    );
    if (settings is Map && settings['version'] == 5) {
      return VaultStorageInspection(
        VaultStorageKind.validVault,
        entryCount: entries.length,
      );
    }
  } on FormatException {
    // Malformed settings: reported as incompatible below.
  }
  return VaultStorageInspection(
    VaultStorageKind.incompatibleVault,
    entryCount: entries.length,
  );
}

/// Whether [entries] hold no file of anybody: nothing at all, or only the
/// folders of a new vault whose making was cut off (the app was closed) before
/// the marker was written. That one is made again instead of refused.
Future<bool> _onlyStartedVault(
  VaultStorage storage,
  List<VaultStorageEntry> entries,
) async {
  if (entries.any(
    (entry) =>
        !entry.isDirectory ||
        !AnthorumVaultPaths.directories.contains(entry.path),
  )) {
    return false;
  }
  for (final entry in entries) {
    // The app's own state: a half-written marker can be here.
    if (entry.path == vaultStateDir) continue;
    final inside = await storage.list(path: entry.path, recursive: true);
    if (inside.any((entry) => !entry.isDirectory)) return false;
  }
  return true;
}

/// Writes the marker again when a vault lost it (a copy without hidden
/// folders) or it is no longer readable (cut or zeroed by a power loss). The
/// app's helper in `_system/` shows that it was a vault. The notes were whole,
/// yet the app opened a new empty vault beside them. A marker that names
/// another version is left alone. Returns whether it wrote one.
Future<bool> _repairVaultMarker(
  VaultStorage storage,
  VaultStorageKind kind,
  bool createIfMissing,
) async {
  const marker = AnthorumVaultPaths.settings;
  if (kind == VaultStorageKind.nonVault) {
    if (!createIfMissing) return false;
  } else if (kind == VaultStorageKind.incompatibleVault) {
    try {
      jsonDecode(await storage.readText(marker));
      return false;
    } on FormatException {
      // Unreadable: repaired below.
    }
  } else {
    return false;
  }
  if (!await storage.exists(AnthorumVaultPaths.helper) &&
      !await storage.exists(AnthorumVaultPaths.newHelper)) {
    return false;
  }
  if (kind == VaultStorageKind.incompatibleVault) {
    await storage.writeBytes(
      '$vaultStateDir/settings.damaged.json',
      await storage.readBytes(marker),
    );
  }
  await storage.writeText(marker, _newMarker);
  return true;
}

final _newMarker = jsonEncode({'name': 'Anthorum', 'version': 5});

const legacyManagedTheme = '''// tylog-theme-version: 1
#let document(body) = {
  set page(paper: "a4", margin: 2cm)
  set text(font: "Libertinus Serif", size: 11pt)
  set heading(numbering: "1.1")
  body
}

''';

const legacyManagedThemeV2 = '''// tylog-theme-version: 2
#let document(body) = {
  if "tylog-page-width" in sys.inputs {
    set page(width: float(sys.inputs.at("tylog-page-width")) * 1pt, height: auto, margin: 12pt)
    set text(font: "Libertinus Serif", size: 11pt)
    show link: it => underline(text(fill: rgb("#1a56c4"), it))
    body
  } else {
    set page(paper: sys.inputs.at("tylog-paper", default: "a4"), margin: 2cm)
    set text(font: "Libertinus Serif", size: 11pt)
    set heading(numbering: "1.1")
    show link: it => underline(text(fill: rgb("#1a56c4"), it))
    body
  }
}

''';

// The first v2 (before W67.C-8 changed it without a version bump); real vaults still carry it.
const legacyManagedThemeV2a = '''// tylog-theme-version: 2
#let document(body) = {
  if "tylog-page-width" in sys.inputs {
    set page(width: float(sys.inputs.at("tylog-page-width")) * 1pt, height: auto, margin: 12pt)
    set text(font: "Libertinus Serif", size: 11pt)
    set heading(numbering: "1.1")
    body
  } else {
    set page(paper: sys.inputs.at("tylog-paper", default: "a4"), margin: 2cm)
    set text(font: "Libertinus Serif", size: 11pt)
    set heading(numbering: "1.1")
    body
  }
}

''';

Future<void> initializeVaultStorage(
  VaultStorage storage, {
  required Map<String, List<int>> managedFiles,
  required String currentHelper,
  required String legacyHelper,
  bool createIfMissing = true,
  void Function(Object error)? onSyncExcludesFailed,
}) async {
  var inspection = await inspectVaultStorage(storage);
  if (await _repairVaultMarker(storage, inspection.kind, createIfMissing)) {
    inspection = await inspectVaultStorage(storage);
  }
  final hasSettings = inspection.kind == VaultStorageKind.validVault;
  if (!hasSettings) {
    if (inspection.kind == VaultStorageKind.incompatibleVault) {
      throw StateError('This vault marker is malformed or unsupported.');
    }
    if (inspection.kind == VaultStorageKind.nonVault) {
      throw StateError(
        'This folder contains other files. Choose an empty folder or an Anthorum v5 vault.',
      );
    }
    if (!createIfMissing) {
      throw StateError(
        'Anthorum vault marker is missing. Reselect the existing vault folder.',
      );
    }
  }
  if (!hasSettings) {
    for (final path in AnthorumVaultPaths.directories) {
      await storage.createDirectory(path);
    }
    await storage.writeText(AnthorumVaultPaths.settings, _newMarker);
    if (!await storage.exists(helperNamePath)) {
      await storage.writeText(helperNamePath, helperNameSetting(newHelperName));
    }
  }

  if (!await storage.exists(AnthorumVaultPaths.helper)) {
    await storage.writeBytes(
      AnthorumVaultPaths.helper,
      managedFiles[AnthorumVaultPaths.helper]!,
    );
  } else {
    final kind = classifyAnthorumHelper(
      await storage.readText(AnthorumVaultPaths.helper),
      current: currentHelper,
      legacy: legacyHelper,
    );
    if (kind == AnthorumHelperKind.legacy ||
        kind == AnthorumHelperKind.outdated) {
      await storage.writeBytes(
        AnthorumVaultPaths.helper,
        managedFiles[AnthorumVaultPaths.helper]!,
      );
    }
  }
  final renamed = managedFiles[AnthorumVaultPaths.newHelper];
  if (renamed != null &&
      (!await storage.exists(AnthorumVaultPaths.newHelper) ||
          classifyAnthorumHelper(
                await storage.readText(AnthorumVaultPaths.newHelper),
                current: utf8.decode(renamed),
              ) ==
              AnthorumHelperKind.outdated)) {
    await storage.writeBytes(AnthorumVaultPaths.newHelper, renamed);
  }
  await loadHelperName(storage);
  for (final path in [AnthorumVaultPaths.theme, AnthorumVaultPaths.export]) {
    if (!await storage.exists(path) ||
        (path == AnthorumVaultPaths.theme &&
            [legacyManagedTheme, legacyManagedThemeV2, legacyManagedThemeV2a]
                .map((theme) => theme.trimRight())
                .contains((await storage.readText(path)).trimRight()))) {
      await storage.writeBytes(path, managedFiles[path]!);
    }
  }
  for (final entry in managedFiles.entries) {
    if (!entry.key.startsWith('_system/packages/')) continue;
    if (!await storage.exists(entry.key) ||
        !_sameBytes(await storage.readBytes(entry.key), entry.value)) {
      await storage.writeBytes(entry.key, entry.value);
    }
  }
  await _pruneStalePackageVersions(storage, managedFiles);
  if (!await storage.exists(AnthorumVaultPaths.bibliography)) {
    await storage.writeText(AnthorumVaultPaths.bibliography, '{}\n');
  }
  final error = await writeSyncExcludes(storage);
  if (error != null) onSyncExcludesFailed?.call(error);
}

/// Android's media scanner skips any folder holding a `.nomedia` file, so vault
/// screenshots and attachments stay out of the gallery.
Future<void> writeNoMedia(VaultStorage storage) async {
  if (!await storage.exists('.nomedia')) {
    await storage.writeBytes('.nomedia', const []);
  }
}

/// Keeps the device-local caches out of a desktop sync client's upload.
///
/// A vault commonly lives *inside* `~/Nextcloud`, and the client uploads
/// whatever it finds there — on a real vault ~27 MB of cache, and because the
/// search index tokenises whole note bodies it carries note text with it,
/// including values from `pswrd:` lines. The client reads `.sync-exclude.lst`
/// from a synced directory, so one file settles it.
///
/// Lives here rather than in the app because the CLI is the context most likely
/// to be pointed at a desktop vault inside a synced folder, and it never called
/// the app's copy — the hardening existed in exactly the place that needed it
/// least.
///
/// Written for every vault, not just detected-managed ones: a vault can be
/// moved into a synced folder later, and a stray exclude file in a folder no
/// client watches is inert. It does not remove what has already been uploaded —
/// that is a deliberate deletion, not something to do behind the user's back.
///
/// Returns why the list could not be written, or null: the vault still opens
/// without it, but the caller should say so somewhere.
Future<Object?> writeSyncExcludes(VaultStorage storage) async {
  const path = '.sync-exclude.lst';
  const contents = '''
# Written by Anthorum. Device-local caches — rebuildable, and large.
# The search index contains note text, so this also keeps note contents out of
# a desktop client's upload.
_index
.anthorum
.tylog
''';
  try {
    if (await storage.exists(path)) {
      // A list the app wrote before the rename names only `.tylog`; a list
      // the user wrote is theirs and stays as it is.
      final existing = await storage.readText(path);
      final ours =
          existing.startsWith('\n# Written by TyLog.') ||
          existing.startsWith('# Written by TyLog.') ||
          existing.startsWith('\n# Written by Anthorum.') ||
          existing.startsWith('# Written by Anthorum.');
      if (ours && !existing.split(RegExp(r'\r?\n')).contains(vaultStateDir)) {
        final end = existing.endsWith('\n') ? '' : '\n';
        await storage.writeText(path, '$existing$end$vaultStateDir\n');
      }
      return null;
    }
    await storage.writeText(path, contents);
    return null;
  } catch (error) {
    return error;
  }
}

/// Delete files under `_system/packages/tylog/<version>/` for versions the
/// managed set no longer ships. Without this every package upgrade leaves
/// its predecessor in the vault forever. Uses only non-recursive listing
/// (this runs on the vault-open fast path, where a recursive scan is the
/// expensive operation) and file-level deletes, so the same code works on
/// SAF-backed storage where directory semantics differ; an empty directory
/// left behind is harmless.
Future<void> _pruneStalePackageVersions(
  VaultStorage storage,
  Map<String, List<int>> managedFiles,
) async {
  const root = '_system/packages/tylog';
  final currentVersions = managedFiles.keys
      .where((k) => k.startsWith('$root/'))
      .map((k) => k.substring(root.length + 1).split('/').first)
      .toSet();
  if (currentVersions.isEmpty) return;
  final List<VaultStorageEntry> versionDirs;
  try {
    versionDirs = await storage.list(path: root);
  } on Object {
    return; // nothing vendored yet
  }
  for (final dir in versionDirs) {
    if (!dir.isDirectory) continue;
    final version = dir.path.split('/').last;
    if (!currentVersions.contains(version)) {
      await _deleteFilesShallowly(storage, dir.path);
    }
  }
}

Future<void> _deleteFilesShallowly(VaultStorage storage, String path) async {
  for (final entry in await storage.list(path: path)) {
    if (entry.isDirectory) {
      await _deleteFilesShallowly(storage, entry.path);
    } else {
      await storage.delete(entry.path);
    }
  }
}

bool _sameBytes(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  for (var i = 0; i < left.length; i++) {
    if (left[i] != right[i]) return false;
  }
  return true;
}

/// Reserves a note id in a caller-owned, in-memory namespace.
String reserveNoteId(String base, Set<String> knownIds) {
  var id = base;
  var suffix = 2;
  while (knownIds.contains(id)) {
    id = '$base-${suffix++}';
  }
  knownIds.add(id);
  return id;
}

/// The saved index, or null if there is none or it cannot be decoded.
Future<VaultIndex?> loadVaultIndex(VaultStorage storage) async {
  if (!await storage.exists(AnthorumVaultPaths.index)) return null;
  try {
    return decodeVaultIndexBytes(
      await storage.readBytes(AnthorumVaultPaths.index),
    );
  } catch (_) {
    return null;
  }
}
