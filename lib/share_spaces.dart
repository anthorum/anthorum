import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/values.dart' show slugify;

import 'index_views.dart';
import 'p2p/live_share.dart';
import 'p2p/p2p_service.dart';
import 'p2p/peer_entry.dart';
import 'vault_registry.dart';
import 'package:anthorum/stay_awake.dart';

/// Said when live updates need the direct link and it does not run.
const kDeviceSyncOff = 'Direct device sync is off. Turn it on in Settings';

/// Uses of the direct link by a shared space. The link goes when the last one
/// ends, so that a check never cuts a sending that still runs.
class LiveShareTurns {
  var _running = 0;

  Future<void> run(
    Future<void> Function() use, {
    required Future<void> Function() idle,
  }) async {
    _running++;
    try {
      await use();
    } finally {
      if (--_running == 0) await idle();
    }
  }
}

/// How the owner is called in messages: the share's "From", else the name of
/// their computer.
String ownerName(ShareSpaceRecord? space, PeerEntry source) =>
    space == null || space.owner.isEmpty ? source.name : space.owner;

/// What a check for updates found, for the person; null when there is nothing
/// to say. [back] are the notes that came back, null when they could not be
/// fetched; [quiet] leaves out that nothing is new.
String? liveShareNews(
  String name,
  LiveShareFetch fetched,
  List<String>? back, {
  required bool quiet,
}) {
  if (fetched.status == LiveShareStatus.unavailable) {
    return quiet
        ? null
        : 'Could not reach $name: ${fetched.error ?? 'offline'}';
  }
  final news = [
    if (fetched.status == LiveShareStatus.updated)
      'Updated to version ${fetched.version}',
    if (back == null && !quiet)
      'Could not get the pages from $name. Check again later',
    if (back != null && back.isNotEmpty)
      '${back.length} ${back.length == 1 ? 'page' : 'pages'} '
          'back from $name, in Library',
  ];
  if (news.isNotEmpty) return news.join('. ');
  return quiet ? null : 'Up to date, version ${fetched.version}';
}

/// Why pictures or recordings did not go, or not all, to [name].
String notSentText(Exception error, int total, String name) => switch (error) {
  DropRefused(:final message) => 'Not sent: $message',
  DropsCut(:final sent, cause: DropRefused(:final message)) =>
    'Sent $sent of $total: $message',
  DropsCut(:final sent, cause: TimeoutException()) =>
    'Sent $sent of $total: the connection is too slow for the others',
  TimeoutException() =>
    'Not sent: the connection to $name is too slow. Try a smaller file',
  DropsCut(:final sent) =>
    'Sent $sent of $total, then $name went away. Send the others again',
  _ => 'Not sent: $name is off or no longer takes your files',
};

/// A HEIC picture as PNG: the models that read pictures don't take HEIC, and
/// a phone that makes such pictures can open them. Others stay as they are,
/// and so does one that this device can't open.
Future<(String, Uint8List)> pictureToSend(String name, Uint8List bytes) async {
  const longest = 2560;
  if (!name.toLowerCase().endsWith('.heic')) return (name, bytes);
  try {
    final codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(bytes),
      getTargetSize: (width, height) => width >= height
          ? ui.TargetImageSize(width: width > longest ? longest : width)
          : ui.TargetImageSize(height: height > longest ? longest : height),
    );
    final image = (await codec.getNextFrame()).image;
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    codec.dispose();
    if (png == null) return (name, bytes);
    return (
      '${name.substring(0, name.length - 5)}.png',
      png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
    );
  } on Exception {
    return (name, bytes);
  }
}

/// App side of sharing (docs/sharing.md): shared spaces on the recipient's
/// device and building a file to send on the owner's.

/// Cheap check before reading a handed-over file: shares travel as
/// `.anthorumshare` or, renamed by a messenger, as a generic binary.
bool mightBeShareFile(String name, String? mime) =>
    isShareFileName(name) ||
    const {
      'application/octet-stream',
      'application/zip',
      'application/x-zip-compressed',
    }.contains(mime);

/// Whether a file handed to Anthorum (shared to it or opened with it) is a
/// share package or a shared vault's Invitation or Changes: by its name, as an
/// age file, or by its manifest, since messengers rename files.
bool looksLikeShareFile(String name, Uint8List bytes) {
  if (isShareFileName(name) || isAgeFile(bytes)) {
    return true;
  }
  // ZIP local file header.
  if (bytes.length < 4 || bytes[0] != 0x50 || bytes[1] != 0x4b) return false;
  if (peekGroupBundle(bytes) != null) return true;
  try {
    parseSharePackage(bytes);
    return true;
  } on FormatException {
    return false;
  }
}

/// Shared spaces among the registry's vaults, by vault id.
Future<Map<String, ShareSpaceRecord>> sharedSpaces(
  List<VaultEntry> entries,
) async {
  final spaces = <String, ShareSpaceRecord>{};
  for (final entry in entries) {
    if (entry.storageKind != 'app-local') continue;
    if (!await File('${entry.path}/$shareSpaceRecordPath').exists()) continue;
    final record = await readShareSpace(entry.storage);
    if (record != null) spaces[entry.id] = record;
  }
  return spaces;
}

/// The Vaults sheet line under a shared space's name.
String sharedSpaceSubtitle(ShareSpaceRecord space) => [
  if (space.owner.isNotEmpty) 'Shared by ${space.owner}' else 'Shared',
  'read-only',
  'version ${space.version}',
].join(' · ');

class OpenedShare {
  const OpenedShare(this.entry, this.result, this.contents);
  final VaultEntry entry;
  final ShareInstallResult result;
  final SharePackageContents contents;
}

/// Installs [contents] into its shared space, creating the space the first
/// time. Throws [StateError] for an older version.
Future<OpenedShare> openSharedPackage(
  VaultRegistry registry,
  SharePackageContents contents, {
  Directory? supportDirectory,
}) async {
  final spaces = await sharedSpaces(registry.entries);
  VaultEntry? entry;
  for (final candidate in registry.entries) {
    final space = spaces[candidate.id];
    if (space != null &&
        space.id == contents.id &&
        space.ownerId == contents.ownerId) {
      entry = candidate;
      break;
    }
  }
  final created = entry == null;
  entry ??= await registry.createAppLocal(
    contents.name,
    supportDirectory: supportDirectory,
  );
  try {
    final result = await installShare(entry.storage, contents);
    return OpenedShare(entry, result, contents);
  } catch (_) {
    if (created) await registry.delete(entry);
    rethrow;
  }
}

/// What the Share sheet shows before anything is sent.
class SharePreview {
  const SharePreview(this.package);
  final SharePackage package;

  SharePlan get plan => package.plan;

  /// What would leave: two previews with the same value show the same.
  String get fingerprint => jsonEncode([
    plan.notePaths,
    plan.assetPaths,
    plan.boardPaths,
    plan.ontologyPaths,
    plan.limitedPeople,
    package.cutLinks,
    package.droppedFields,
    package.droppedBoardCards,
    warnings,
  ]);

  /// "12 pages · 3 files · 1 whiteboard".
  String get contents {
    final p = plan;
    String count(int n, String one, String many) => '$n ${n == 1 ? one : many}';
    return [
      count(p.notes.length, 'page', 'pages'),
      if (p.assetPaths.isNotEmpty) count(p.assetPaths.length, 'file', 'files'),
      if (p.boardPaths.isNotEmpty)
        count(p.boardPaths.length, 'whiteboard', 'whiteboards'),
    ].join(' · ');
  }

  /// Lines on what the filters removed or changed.
  List<String> get changes => [
    if (package.cutLinks.isNotEmpty)
      '${package.cutLinks.length} '
          '${package.cutLinks.length == 1 ? 'link' : 'links'} to pages '
          'outside the share become plain text',
    if (plan.limitedPeople.isNotEmpty)
      '${plan.limitedPeople.length} living '
          '${plan.limitedPeople.length == 1 ? 'person shows' : 'people show'} '
          'name and birth year only',
    if (package.droppedFields.isNotEmpty)
      'Removed: ${package.droppedFields.keys.join(', ')}',
    if (package.droppedBoardCards > 0)
      '${package.droppedBoardCards} whiteboard '
          '${package.droppedBoardCards == 1 ? 'card' : 'cards'} '
          'for unshared pages left out',
  ];

  List<String> get warnings => [
    for (final w in package.warnings) shareWarningText(w),
  ];
}

String shareWarningText(ShareWarning warning) => switch (warning) {
  ShareWarning.personNotesWithoutPassword =>
    'Pages about people go without a password: anyone who gets the file can read them',
  ShareWarning.personNotesToGithub =>
    'Pages about people would go to GitHub, a public place',
  ShareWarning.empty => 'Nothing matches this share yet',
  ShareWarning.missingParts =>
    'A whiteboard or family pack named here is missing',
};

Future<SharePreview> previewShare(
  VaultStorage storage,
  VaultIndex index,
  ShareRecord record,
) async => SharePreview(
  await StayAwake.during(
    'Exporting',
    () => buildSharePackage(
      storage,
      index,
      record,
      ownerId: '0' * 32,
      ownerName: '',
      builtAt: DateTime.utc(2000),
    ),
  ),
);

/// A built, possibly locked file ready to send, and the passphrase to tell
/// recipients when one was made.
class ShareFile {
  const ShareFile(this.bytes, this.version, this.passphrase);
  final Uint8List bytes;
  final int version;
  final String? passphrase;
}

/// Builds the next version of [record], locks it with a new passphrase when
/// its password checkbox is on (and [lock] is true), and records the version
/// in the vault. Live recipients get the unlocked copy over P2P, whose tunnel
/// is encrypted.
Future<ShareFile> buildShareFile(
  VaultStorage storage,
  VaultIndex index,
  ShareRecord record, {
  DateTime? now,
  bool lock = true,
}) async {
  final when = (now ?? DateTime.now()).toUtc();
  final package = await StayAwake.during(
    'Exporting',
    () async => buildSharePackage(
      storage,
      index,
      record,
      ownerId: await ensureShareOwnerId(storage),
      ownerName: record.from,
      builtAt: when,
    ),
  );
  final version = package.manifest['version'] as int;
  String? passphrase;
  var bytes = package.zip;
  if (record.password && lock) {
    passphrase = generateSharePassphrase();
    bytes = await lockSharePackage(bytes, passphrase: passphrase);
  }
  await writeShareRecord(
    storage,
    record.copyWith(version: version, builtAt: when.toIso8601String()),
  );
  await storeLivePackage(
    storage,
    record.id,
    version,
    package.zip,
    digest: liveDigest(package.manifest),
  );
  return ShareFile(bytes, version, passphrase);
}

/// What the stored packages were last found equal to, by share id, and at
/// which revision of the index: a changed note comes with another one.
final _unchanged =
    Expando<Map<String, ({String from, int revision, DateTime at})>>();

/// The parts of a share the index does not hold: its rules and its boards.
Future<String> _livePackageSource(
  VaultStorage storage,
  ShareRecord record,
) async {
  final paths = [
    for (final id in record.boards) boardPath(id),
    for (final id in record.ontologies) '$ontologyDir/$id.json',
  ];
  return jsonEncode([
    record.toJson()
      ..remove('version')
      ..remove('builtAt'),
    for (final path in paths)
      await storage.exists(path) ? await storage.readText(path) : null,
  ]);
}

/// The package a live recipient gets: the stored one while the share's
/// content is the same, otherwise a new version built now. For the same notes,
/// rules and boards nothing is built again within ten minutes, so many checks
/// cost one; only a picture replaced under its name waits that long.
Future<LivePackage?> currentLivePackage(
  VaultStorage storage,
  VaultIndex index,
  String id, {
  DateTime? now,
}) async {
  ShareRecord? record;
  for (final candidate in await listShareRecords(storage)) {
    if (candidate.id == id) record = candidate;
  }
  if (record == null) return null;
  final stored = await readLivePackage(storage, id);
  final when = (now ?? DateTime.now()).toUtc();
  final from = await _livePackageSource(storage, record);
  final known = _unchanged[index] ??= {};
  final last = known[id];
  final revision = index.viewsRevision;
  if (stored != null &&
      last != null &&
      last.from == from &&
      last.revision == revision &&
      when.difference(last.at).abs() < const Duration(minutes: 10)) {
    return stored;
  }
  final shared = record;
  final package = await StayAwake.during(
    'Exporting',
    () async => buildSharePackage(
      storage,
      index,
      shared,
      ownerId: await ensureShareOwnerId(storage),
      ownerName: shared.from,
      builtAt: when,
    ),
  );
  final digest = liveDigest(package.manifest);
  if (stored != null && stored.digest == digest) {
    known[id] = (from: from, revision: revision, at: when);
    return stored;
  }
  if (package.plan.notes.isEmpty) return stored;
  final version = package.manifest['version'] as int;
  await writeShareRecord(
    storage,
    record.copyWith(version: version, builtAt: when.toIso8601String()),
  );
  await storeLivePackage(storage, id, version, package.zip, digest: digest);
  known[id] = (from: from, revision: revision, at: when);
  return LivePackage(version, package.zip, digest);
}

/// A new share's record: the family preset selects the family tree.
ShareRecord newShareRecord({
  required String name,
  required List<String> tags,
  bool family = false,
  bool password = true,
}) {
  final select = ShareSelect(tags: tags);
  final id = slugify(
    name,
    max: 64,
    fallback: 'share-${DateTime.now().millisecondsSinceEpoch}',
  );
  return ShareRecord(
    id: id,
    name: name,
    select: select,
    boards: family ? const ['family'] : const [],
    ontologies: family ? const ['family'] : const [],
    living: ShareRecord.defaultLiving(select),
    password: password,
  );
}

/// Stops sending the open vault's share [shareId] to the devices [ids], and
/// stops taking files from them. [service] is null while P2P is off.
Future<void> removeShareDevices(
  VaultRegistry registry,
  P2pService? service,
  String shareId,
  List<String> ids,
) async {
  if (service != null) {
    for (final id in ids) {
      await service.removeRecipient(id, shareId: shareId);
    }
  } else if (ids.isNotEmpty) {
    await registry.setShareRecipients(registry.active.id, [
      for (final r in registry.active.shareRecipients)
        if (!ids.contains(r.nodeId) || !r.shares.contains(shareId))
          r
        else if (r.shares.length > 1)
          r.copyWith(shares: [...r.shares]..remove(shareId)),
    ]);
  }
}
