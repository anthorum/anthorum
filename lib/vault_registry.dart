import 'dart:async';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'p2p/peer_entry.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show VoidCallback, visibleForTesting;
import 'package:anthorum_core/anthorum_core.dart' show AppPaths, corruptCopyOf;
import 'package:path_provider/path_provider.dart';

import 'package:anthorum_ui/anthorum_home.dart';
import 'nextcloud_sync.dart';
import 'vault_lock.dart';
import 'vault.dart';
import 'package:anthorum_ui/secure_storage.dart' show SecretNotKept;
import 'package:anthorum_ui/vault_storage.dart';

String readableVaultLocation(String location) {
  if (!location.startsWith('content://')) return location;
  final tree = location.indexOf('/tree/');
  final candidates = [
    if (tree >= 0) location.substring(tree + 6).split('/').first,
    location.split('/').last,
  ];
  for (final candidate in candidates) {
    if (candidate.isEmpty) continue;
    try {
      final decoded = Uri.decodeComponent(candidate)
          .replaceFirst(RegExp(r'^(?:raw|primary|msf):/*'), '')
          .replaceFirst(RegExp(r'^/?storage/emulated/0/+'), '');
      if (decoded.isNotEmpty) return decoded;
    } on FormatException {
      // Try the last path segment, then fall back to the original URI.
    }
  }
  return location;
}

class RecentNote {
  const RecentNote({
    required this.path,
    required this.openedAt,
    this.progress = 0,
    bool finished = false,
  }) : finished = finished || progress >= doneAt;

  /// Read this far, a page counts as read to its end.
  static const doneAt = 0.98;

  final String path;
  final DateTime openedAt;
  final double progress;

  /// Was read to its end once; opening it again does not take that away.
  final bool finished;

  /// The last opened of two records of one page; finished in either is
  /// finished.
  RecentNote merge(RecentNote other) {
    final last = other.openedAt.isAfter(openedAt) ? other : this;
    if (last.finished || !(finished || other.finished)) return last;
    return RecentNote(
      path: last.path,
      openedAt: last.openedAt,
      progress: last.progress,
      finished: true,
    );
  }

  Map<String, Object?> toJson() => {
    'path': path,
    'openedAt': openedAt.toIso8601String(),
    if (progress > 0) 'progress': progress,
    if (finished) 'finished': true,
  };

  /// Null for an entry that can't be read: a list of recent notes must never
  /// cost the vault it belongs to.
  static RecentNote? tryParse(Object? json) {
    if (json is! Map) return null;
    final path = json['path'];
    final openedAt = DateTime.tryParse('${json['openedAt']}');
    if (path is! String || openedAt == null) return null;
    final progress = json['progress'];
    return RecentNote(
      path: path,
      openedAt: openedAt,
      progress: progress is num ? progress.toDouble() : 0,
      finished: json['finished'] == true,
    );
  }
}

class VaultEntry {
  const VaultEntry({
    required this.id,
    required this.name,
    required this.path,
    this.storageKind = 'local-path',
    this.treeUri,
    this.backupPath,
    this.cloud,
    this.recent = const [],
    this.seenArticles,
    this.peers = const [],
    this.shareRecipients = const [],
    this.shareSource,
    this.cloudSyncedAt,
  });

  final String id;
  final String name;
  final String path;
  final String storageKind;
  final String? treeUri;
  final String? backupPath;
  final NextcloudConfig? cloud;
  final List<RecentNote> recent;
  final List<String>? seenArticles;

  /// Devices paired with this vault for P2P sync.
  final List<PeerEntry> peers;

  /// Devices that fetch this vault's live shares (docs/sharing.md): they get
  /// the share packages named in [PeerEntry.shares] and nothing else. A
  /// separate key, so an older app never mistakes them for sync peers.
  final List<PeerEntry> shareRecipients;

  /// On a shared space: the owner's device it fetches live updates from.
  final PeerEntry? shareSource;

  /// When it last synced with Nextcloud, kept for when it is closed.
  final DateTime? cloudSyncedAt;

  VaultStorage get storage => storageKind == 'android-tree'
      ? AndroidTreeVaultStorage(uri: treeUri!, name: name)
      : LocalVaultStorage(Directory(path));

  VaultEntry copyWith({
    String? id,
    String? name,
    String? path,
    String? storageKind,
    String? treeUri,
    String? backupPath,
    NextcloudConfig? cloud,
    List<RecentNote>? recent,
    List<String>? seenArticles,
    List<PeerEntry>? peers,
    List<PeerEntry>? shareRecipients,
    PeerEntry? shareSource,
    DateTime? cloudSyncedAt,
    bool forgetCloudSync = false,
  }) => VaultEntry(
    id: id ?? this.id,
    name: name ?? this.name,
    path: path ?? this.path,
    storageKind: storageKind ?? this.storageKind,
    treeUri: treeUri ?? this.treeUri,
    backupPath: backupPath ?? this.backupPath,
    cloud: cloud ?? this.cloud,
    recent: recent ?? this.recent,
    seenArticles: seenArticles ?? this.seenArticles,
    peers: peers ?? this.peers,
    shareRecipients: shareRecipients ?? this.shareRecipients,
    shareSource: shareSource ?? this.shareSource,
    cloudSyncedAt: forgetCloudSync ? null : cloudSyncedAt ?? this.cloudSyncedAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'storage': storageKind == 'android-tree'
        ? {'kind': storageKind, 'uri': treeUri, 'name': name}
        : {'kind': storageKind, 'path': path},
    if (backupPath != null) 'backupPath': backupPath,
    if (cloud != null) 'nextcloud': cloud!.toJson(),
    if (recent.isNotEmpty) 'recent': recent.map((r) => r.toJson()).toList(),
    if (seenArticles != null) 'seenArticles': seenArticles,
    if (peers.isNotEmpty) 'peers': peers.map((p) => p.toJson()).toList(),
    if (shareRecipients.isNotEmpty)
      'shareRecipients': shareRecipients.map((p) => p.toJson()).toList(),
    if (shareSource != null) 'shareSource': shareSource!.toJson(),
    if (cloudSyncedAt != null)
      'cloudSyncedAt': cloudSyncedAt!.toUtc().toIso8601String(),
  };

  factory VaultEntry.fromJson(Map<String, Object?> json) {
    final storage = json['storage'] is Map
        ? (json['storage'] as Map).cast<String, Object?>()
        : <String, Object?>{
            'kind': 'local-path',
            'path': json['path'] as String? ?? '',
          };
    final kind = storage['kind'] as String? ?? 'local-path';
    final name = json['name'] as String? ?? storage['name'] as String? ?? 'Box';
    return VaultEntry(
      id: json['id'] as String,
      name: name,
      path: storage['path'] as String? ?? '',
      storageKind: kind,
      treeUri: storage['uri'] as String?,
      backupPath: json['backupPath'] as String?,
      cloud: json['nextcloud'] is Map
          ? NextcloudConfig.fromJson(
              (json['nextcloud'] as Map).cast<String, Object?>(),
            )
          : null,
      peers: json['peers'] is List
          ? (json['peers'] as List).map(PeerEntry.fromJson).nonNulls.toList()
          : const [],
      shareRecipients: json['shareRecipients'] is List
          ? (json['shareRecipients'] as List)
                .map(PeerEntry.fromJson)
                .nonNulls
                .where((peer) => peer.shares.isNotEmpty)
                .toList()
          : const [],
      shareSource: PeerEntry.fromJson(json['shareSource']),
      cloudSyncedAt: DateTime.tryParse('${json['cloudSyncedAt']}'),
      recent: json['recent'] is List
          ? (json['recent'] as List).map(RecentNote.tryParse).nonNulls.toList()
          : const [],
      seenArticles: json['seenArticles'] is List
          ? [for (final x in json['seenArticles'] as List) '$x']
          : null,
    );
  }
}

bool vaultNeedsAndroidTreeMigration(VaultEntry entry, {bool? android}) =>
    (android ?? Platform.isAndroid) &&
    entry.storageKind != 'android-tree' &&
    entry.storageKind != 'app-local';

bool shouldCreateDefaultReplacementVault({
  required bool entriesEmpty,
  bool? android,
}) => entriesEmpty && !(android ?? Platform.isAndroid);

String rebaseIosVaultPath(String path, String documentsPath, {bool? ios}) {
  if (!(ios ?? Platform.isIOS)) return path;
  final match = RegExp(
    r'^/var/mobile/Containers/Data/Application/[^/]+/Documents/(.+)$',
  ).firstMatch(path);
  return match == null ? path : '$documentsPath/${match.group(1)}';
}

/// Where a vault at [path] is once its Anthorum folder is at [home], or null
/// when it is where the list says. The folder can be a copy, a restored backup
/// or moved to another computer ([savedHome] is where the list was written),
/// and the vaults inside it came along. A list written up to 0.50.1 does not
/// say where: then only a vault that is gone, and that was directly in a
/// folder called Anthorum, is looked for.
String? vaultPathInHome(
  String path, {
  required String home,
  required String? savedHome,
  bool Function(String path)? exists,
}) {
  final there = exists ?? (path) => Directory(path).existsSync();
  List<String> parts(String path) => path.split(RegExp(r'[/\\]'));
  final at = parts(path);
  final List<String> inside;
  if (savedHome != null) {
    final from = parts(savedHome);
    if (savedHome == home ||
        at.length <= from.length ||
        at.take(from.length).join('/') != from.join('/')) {
      return null;
    }
    inside = at.sublist(from.length);
  } else {
    if (at.length < 2 || at[at.length - 2] != 'Anthorum' || there(path)) {
      return null;
    }
    inside = [at.last];
  }
  final moved = [home, ...inside].join(Platform.pathSeparator);
  return inside.last.isNotEmpty && moved != path && there(moved) ? moved : null;
}

/// Where a computer's first vault goes, and the one made after the last was
/// deleted: in the chosen Anthorum folder, unless ANTHORUM_VAULT_DIR names one.
Future<String> firstVaultPath([Directory? documents]) async {
  final named = Platform.environment['ANTHORUM_VAULT_DIR']?.trim() ?? '';
  return AnthorumHome.active && named.isEmpty
      ? AppPaths.current().firstVault
      : defaultVaultDirectory(
          documents ?? await getApplicationDocumentsDirectory(),
        ).absolute.path;
}

class VaultRegistry {
  VaultRegistry(
    this.file,
    this.entries,
    this.activeId, {
    this.onboardingComplete = true,
    this.readingFontScale = 1,
    this.readingNightMode = false,
    this.themeMode = 'system',
    this.pdfPaper = 'a4',
    this.batteryMode = 'auto',
    this.autoUpdate = true,
    this.updateCheckedAt,
    this.screenshotsMode = 'off',
    this.screenshotsTime = '03:00',
    this.screenshotsFolder,
    this.sendScreenshots,
    this.sendScreenshotsFrom,
    this.screenshotScripts,
    this.onlineBox,
    this.onlineKeys = const [],
    this.shelfPrefs = const {},
    this.deviceTags = const {},
    this.vaultOffers = const [],
    this.keepSyncingAsked = false,
    this.boxPageShown = false,
    this.pausedDevices = const [],
    this.pausedVaults = const [],
    this.syncPaces = const {},
    this.syncWindowAt,
    this.loadWarning,
    String? deviceId,
  }) : deviceId = deviceId ?? newDeviceId();

  final File file;
  final String? loadWarning;
  final List<VaultEntry> entries;
  String activeId;
  bool onboardingComplete;
  double readingFontScale;
  bool readingNightMode;

  /// App-wide appearance: 'system' | 'light' | 'dark'. Stored as a string so
  /// this Flutter-free file stays independent of `ThemeMode`.
  String themeMode;
  String pdfPaper;

  /// Phones: 'auto' (low battery or power saver) | 'on' | 'off'; see
  /// `lib/battery_mode.dart`.
  String batteryMode;

  /// Android: check GitHub for a new release about once a day (on by default).
  bool autoUpdate;

  /// When the automatic update check last reached GitHub.
  DateTime? updateCheckedAt;
  String screenshotsMode;
  String screenshotsTime;

  /// This Mac's screenshot scripts folder; null = the default under ~/Nextcloud.
  String? screenshotsFolder;

  /// Whether this device sends its own screenshots to Nextcloud. Null: not
  /// asked yet, so nothing is sent.
  bool? sendScreenshots;

  /// Older screenshots stay here: when the first yes was given.
  DateTime? sendScreenshotsFrom;

  /// The screenshot scripts this device may run (`screenshotScriptsHash`).
  String? screenshotScripts;

  /// The box that chats on the web reach through this computer, by id
  /// (`lib/online_access.dart`). One at a time: there is one address.
  String? onlineBox;

  /// The boxes a key was made for, by id. The key itself is never kept.
  List<String> onlineKeys;

  /// Called when [onlineBox] leaves the list.
  VoidCallback? onOnlineGone;

  /// Article-shelf filter/sort/group choices, persisted so they survive an app
  /// restart (e.g. `{'status': 'unread', 'sort': 'relevance'}`).
  Map<String, String> shelfPrefs;

  /// Tags on paired devices (e.g. `family`), keyed by P2P node id. App-wide,
  /// like the node key, so a device keeps its tags in every vault.
  Map<String, List<String>> deviceTags;

  /// Vaults paired devices offered this one, waiting for an answer (SO.2).
  List<PendingVaultOffer> vaultOffers;

  /// Android: the one-time "Keep Anthorum syncing" battery prompt was shown.
  bool keepSyncingAsked;

  /// The first tap on a box in the list showed the page of that box.
  bool boxPageShown;

  /// Paired devices whose P2P sync is paused, by node id (in every vault).
  List<String> pausedDevices;

  /// Vaults whose P2P sync is paused, by vault id.
  List<String> pausedVaults;

  /// How often sync runs by itself per kind of connection, and when it last
  /// did so at a set time; see `lib/sync_when.dart`.
  Map<String, String> syncPaces;
  DateTime? syncWindowAt;

  /// Stable per-install identifier, used to name this device's reading-state
  /// file inside the vault (`_system/reading/<deviceId>.json`).
  final String deviceId;
  Future<void> _pendingSave = Future.value();

  static String newDeviceId() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(16).toRadixString(16),
    ).join();
  }

  VaultEntry get active => entries.firstWhere((entry) => entry.id == activeId);

  /// The Anthorum folder of this computer; null on a phone.
  @visibleForTesting
  static String? Function() anthorumFolder = _anthorumFolder;
  static String? _anthorumFolder() =>
      AnthorumHome.active ? AppPaths.current().anthorum : null;

  static Future<VaultRegistry> load() async {
    final documents = await getApplicationDocumentsDirectory();
    // A computer keeps vaults.json in the Anthorum folder (docs/app-folders.md).
    final file = File('${(await registryDirectory()).path}/vaults.json');
    try {
      return await _load(file, documents);
    } catch (error, stack) {
      if (error is! FormatException && error is! TypeError) rethrow;
      unawaited(AppLog.instance?.record('vaults.json', error, stack));
      final kept = corruptCopyOf(file);
      await file.rename(kept.path);
      // With the file gone this is a first start: the same setup, at once.
      return _load(
        file,
        documents,
        'The list of boxes could not be read. No box was changed. Add your '
        'other boxes again under Boxes, with New box. The old '
        'list is kept as ${kept.uri.pathSegments.last}.',
      );
    }
  }

  static Future<VaultRegistry> _load(
    File file,
    Directory documents, [
    String? loadWarning,
  ]) async {
    // One odd value costs that value: a setting falls back to its default, a
    // vault that can't be read is left out and the file is kept as a copy.
    final json = await file.exists()
        // As bytes: a text that is not UTF-8 is a damaged list then, where
        // [File.readAsString] says that the disk failed.
        ? jsonDecode(utf8.decode(await file.readAsBytes()))
              as Map<String, Object?>
        : const <String, Object?>{'vaults': <Object?>[]};
    final parsed = <VaultEntry>[];
    var unreadable = 0;
    for (final item in json['vaults'] as List) {
      try {
        parsed.add(VaultEntry.fromJson((item as Map).cast<String, Object?>()));
      } on TypeError {
        unreadable++;
      }
    }
    if (parsed.isEmpty && unreadable > 0) {
      throw const FormatException('No box in it can be read');
    }
    if (unreadable > 0) {
      final kept = corruptCopyOf(file);
      await file.copy(kept.path);
      loadWarning =
          '$unreadable of ${parsed.length + unreadable} boxes could not be '
          'read. The list is kept as ${kept.uri.pathSegments.last}; add the '
          'folder again under Boxes.';
    }
    final home = anthorumFolder();
    final savedHome = switch (json['folder']) {
      final String folder when folder.isNotEmpty => folder,
      _ => null,
    };
    var migrated = unreadable > 0 || home != null && home != savedHome;
    // Hydrate each cloud password from the OS keystore (migrating any legacy
    // inline password out of vaults.json on first load after upgrade).
    final entries = <VaultEntry>[];
    for (var entry in parsed) {
      // Older builds could register a vault's old folder again under the
      // id of its app-storage copy; give the later entry its own id.
      if (entries.any((item) => item.id == entry.id)) {
        entry = entry.copyWith(
          id: _uniqueId(entry.treeUri ?? entry.path, entries),
        );
        migrated = true;
      }
      final rebasedPath = rebaseIosVaultPath(entry.path, documents.path);
      if (rebasedPath != entry.path && await Directory(rebasedPath).exists()) {
        entry = entry.copyWith(path: rebasedPath);
        migrated = true;
      }
      // The id stays: passwords, paired devices and the database belong to it.
      if (home != null && entry.storageKind != 'android-tree') {
        final moved = vaultPathInHome(
          entry.path,
          home: home,
          savedHome: savedHome,
        );
        if (moved != null && !parsed.any((other) => other.path == moved)) {
          entry = entry.copyWith(path: moved);
          migrated = true;
        }
      }
      final cloud = entry.cloud;
      if (cloud == null) {
        entries.add(entry);
        continue;
      }
      // Keystore access can fail (e.g. macOS keychain entitlement/signature
      // mismatch on dev runs). A local vault must still open, so fall back
      // to whatever the entry already carries instead of aborting startup.
      try {
        final secret = await NextcloudConfig.readSecret(
          vaultId: entry.id,
        ).timeout(const Duration(seconds: 5));
        if (secret != null) {
          entries.add(entry.copyWith(cloud: cloud.withPassword(secret)));
        } else {
          if (cloud.password.isNotEmpty) {
            await cloud.saveSecret(vaultId: entry.id);
            entry = entry.copyWith(cloud: cloud.withPassword(cloud.password));
            migrated = true;
          }
          entries.add(entry);
        }
      } on Exception {
        entries.add(entry);
      }
    }
    String? text(String key) => switch (json[key]) {
      final String value when value.isNotEmpty => value,
      _ => null,
    };
    String oneOf(String key, List<String> allowed, String other) =>
        allowed.contains(json[key]) ? json[key] as String : other;
    final active = text('active');
    final storedDeviceId = text('deviceId');
    // Every setting is kept, also when no vault is left: a new device id would
    // make this device a stranger to the others.
    final registry = VaultRegistry(
      file,
      entries,
      entries.isEmpty
          ? ''
          : entries.any((entry) => entry.id == active)
          ? active!
          : entries.first.id,
      onboardingComplete:
          entries.isNotEmpty && json['onboardingComplete'] != false,
      readingFontScale: _readingFontScale(json['readingFontScale']),
      readingNightMode: json['readingNightMode'] == true,
      themeMode: text('themeMode') ?? 'system',
      pdfPaper: oneOf('pdfPaper', const [
        'a4',
        'us-letter',
        'a5',
        'us-legal',
      ], 'a4'),
      batteryMode: oneOf('batteryMode', const ['auto', 'on', 'off'], 'auto'),
      autoUpdate: json['autoUpdate'] != false,
      updateCheckedAt: DateTime.tryParse(text('updateCheckedAt') ?? ''),
      screenshotsMode: oneOf('screenshotsMode', const [
        'off',
        'watch',
        'schedule',
        'both',
      ], 'off'),
      screenshotsTime: _screenshotsTime(json['screenshotsTime']),
      screenshotsFolder: text('screenshotsFolder'),
      sendScreenshots: switch (json['sendScreenshots']) {
        final bool on => on,
        _ => null,
      },
      sendScreenshotsFrom: DateTime.tryParse(text('sendScreenshotsFrom') ?? ''),
      screenshotScripts: text('screenshotScripts'),
      onlineBox: entries.any((entry) => entry.id == json['onlineBox'])
          ? text('onlineBox')
          : null,
      onlineKeys: _strings(json['onlineKeys']),
      shelfPrefs: switch (json['shelfPrefs']) {
        final Map prefs => prefs.map((k, v) => MapEntry('$k', '$v')),
        _ => const {},
      },
      deviceTags: _deviceTags(json['deviceTags']),
      keepSyncingAsked: json['keepSyncingAsked'] == true,
      boxPageShown: json['boxPageShown'] == true,
      pausedDevices: _strings(json['pausedDevices']),
      pausedVaults: _strings(json['pausedVaults']),
      syncPaces: switch (json['syncPaces']) {
        final Map paces => paces.map((k, v) => MapEntry('$k', '$v')),
        _ => const {},
      },
      syncWindowAt: DateTime.tryParse(text('syncWindowAt') ?? ''),
      vaultOffers: json['vaultOffers'] is List
          ? (json['vaultOffers'] as List)
                .map(PendingVaultOffer.fromJson)
                .nonNulls
                .toList()
          : const [],
      loadWarning: loadWarning,
      deviceId: storedDeviceId,
    );
    if (entries.isNotEmpty) {
      // Rewrite vaults.json without the now-migrated inline passwords
      // (and persist a freshly generated deviceId).
      if (migrated || storedDeviceId == null) await registry.save();
      return registry;
    }
    if (!Platform.isAndroid) {
      final root = await firstVaultPath(documents);
      final legacyCloud = await NextcloudConfig.load();
      final entry = VaultEntry(
        id: _id(root),
        name: _name(root),
        path: root,
        cloud: legacyCloud,
      );
      // Key the legacy single-vault password under this entry's id.
      try {
        await legacyCloud?.saveSecret(vaultId: entry.id);
      } on SecretNotKept catch (error, stack) {
        // The vault opens all the same; the password is asked for again.
        unawaited(
          AppLog.instance?.record('keep the sync password', error, stack),
        );
      }
      registry.entries.add(entry);
      registry.activeId = entry.id;
    }
    await registry.save();
    return registry;
  }

  /// An id no registered vault uses. A vault moved to app storage keeps the
  /// id of its old folder, so adding that folder again must not reuse it:
  /// two entries with one id both show as selected and forget removes both.
  String _freeId(String location) => _uniqueId(location, entries);

  Future<VaultEntry> add(String path) async {
    final normalized = Directory(path).absolute.path;
    final existing = entries
        .where((entry) => entry.path == normalized)
        .firstOrNull;
    if (existing != null) return existing;
    final entry = VaultEntry(
      id: _freeId(normalized),
      name: _name(normalized),
      path: normalized,
    );
    entries.add(entry);
    await save();
    return entry;
  }

  /// Throws when the folder of a vault that was in use is not there, such as
  /// on a disk that is not connected: opening it would make an empty vault in
  /// its place.
  Future<void> checkFolder(VaultEntry entry) async {
    if (!onboardingComplete ||
        entry.storageKind == 'android-tree' ||
        await Directory(entry.path).exists()) {
      return;
    }
    throw StateError(
      'Its folder is not there. It may be on a disk that is not connected.',
    );
  }

  /// A new, empty vault in a folder of its own beside [entry]'s.
  Future<VaultEntry> addBeside(VaultEntry entry) async {
    var suffix = 2;
    while (await FileSystemEntity.type('${entry.path}-$suffix') !=
        FileSystemEntityType.notFound) {
      suffix++;
    }
    final path = '${entry.path}-$suffix';
    await Vault(Directory(path)).ensureCreated();
    return add(path);
  }

  Future<Directory> _newAppDirectory(String name, Directory? support) async {
    final root = support ?? await getApplicationSupportDirectory();
    final parent = await Directory(
      '${root.absolute.path}/vaults',
    ).create(recursive: true);
    final safe = name.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return parent.createTemp('${safe.isEmpty ? 'Vault' : safe}-');
  }

  Future<VaultEntry> createAppLocal(
    String name, {
    Directory? supportDirectory,
  }) async {
    final directory = await _newAppDirectory(name, supportDirectory);
    final entry = VaultEntry(
      id: _freeId(directory.path),
      name: name,
      path: directory.path,
      storageKind: 'app-local',
    );
    try {
      await Vault.withStorage(entry.storage).ensureCreated();
      entries.add(entry);
      await save();
      return entry;
    } catch (_) {
      entries.remove(entry);
      await directory.delete(recursive: true);
      rethrow;
    }
  }

  Future<VaultEntry> moveToAppStorage(
    VaultEntry entry, {
    Directory? supportDirectory,
    void Function(int done, int total)? onProgress,
    Future<void> Function(VaultEntry entry)? onOpen,
  }) async {
    if (entry.storageKind != 'android-tree') {
      throw ArgumentError('Only external boxes can be moved');
    }
    final index = entries.indexWhere((item) => item.id == entry.id);
    if (index < 0) throw StateError('Box is no longer registered');
    final source = entry.storage as AndroidTreeVaultStorage;
    Directory? directory;
    final previousActive = activeId;
    var replaced = false;
    var saved = false;
    var syncAcquired = false;
    var lockAcquired = false;
    try {
      // Serialize with actual SAF sync as well as the cross-engine owner file.
      await source.acquireSync();
      syncAcquired = true;
      if (await VaultLock.currentOwner(source) != null ||
          !await VaultLock.acquire(
            source,
            'ui',
            // Long enough for a ~20k-file SAF copy; a killed copy must not
            // block background sync for a day.
            validFor: const Duration(hours: 2),
          )) {
        throw StateError('Box is busy; try again after sync finishes');
      }
      lockAcquired = true;
      directory = await _newAppDirectory(entry.name, supportDirectory);
      final destination = LocalVaultStorage(directory);
      await copyVaultStorage(source, destination, onProgress: onProgress);
      await verifyMatchingVaultStorage(source, destination);
      // Release the native gate before committing so release errors also roll back.
      // The owner file continues to exclude background runs until the move ends.
      await source.releaseSync();
      syncAcquired = false;
      final moved = VaultEntry(
        id: entry.id,
        name: entry.name,
        path: directory.path,
        storageKind: 'app-local',
        backupPath: entry.treeUri,
        cloud: entry.cloud,
        recent: entry.recent,
        seenArticles: entry.seenArticles,
        peers: entry.peers,
        shareRecipients: entry.shareRecipients,
        shareSource: entry.shareSource,
      );
      entries[index] = moved;
      activeId = moved.id;
      replaced = true;
      await save();
      saved = true;
      await onOpen?.call(moved);
      return moved;
    } catch (_) {
      if (replaced) {
        entries[index] = entry;
        activeId = previousActive;
        // Atomic save failures leave the prior registry intact. If opening
        // failed after commit, restore it before removing the copied files.
        if (saved) await save();
      }
      if (directory != null) await directory.delete(recursive: true);
      rethrow;
    } finally {
      try {
        if (lockAcquired) await VaultLock.release(source, 'ui');
      } finally {
        if (syncAcquired) await source.releaseSync();
      }
    }
  }

  Future<VaultEntry> addTree(AndroidTreeSelection selection) async {
    final existing = entries
        .where((entry) => entry.treeUri == selection.uri)
        .firstOrNull;
    if (existing != null) return existing;
    final entry = VaultEntry(
      id: _freeId(selection.uri),
      name: selection.name,
      path: '',
      storageKind: 'android-tree',
      treeUri: selection.uri,
    );
    entries.add(entry);
    await save();
    return entry;
  }

  Future<VaultEntry> migrateToTree(
    VaultEntry entry,
    AndroidTreeSelection selection,
  ) async {
    final destination = AndroidTreeVaultStorage(
      uri: selection.uri,
      name: selection.name,
    );
    if ((await destination.list()).isEmpty) {
      await copyVaultStorage(entry.storage, destination);
    } else {
      await verifyMatchingVaultStorage(entry.storage, destination);
    }
    final migrated = entry.copyWith(
      name: selection.name,
      storageKind: 'android-tree',
      treeUri: selection.uri,
      backupPath: entry.path,
    );
    entries[entries.indexWhere((item) => item.id == entry.id)] = migrated;
    await save();
    return migrated;
  }

  Future<VaultEntry> rebindTree(
    VaultEntry entry,
    AndroidTreeSelection selection,
  ) async {
    final rebound = entry.copyWith(
      name: selection.name,
      storageKind: 'android-tree',
      treeUri: selection.uri,
    );
    entries[entries.indexWhere((item) => item.id == entry.id)] = rebound;
    await save();
    return rebound;
  }

  Future<void> select(VaultEntry entry) async {
    _activate(entry.id);
    await save();
  }

  /// A list's filter names kinds, tags and people of the vault it was set in:
  /// in another vault it would hide everything.
  void _activate(String id) {
    if (id == activeId) return;
    activeId = id;
    shelfPrefs = {
      for (final MapEntry(:key, :value) in shelfPrefs.entries)
        key: key.startsWith('list.') && key.endsWith('.view')
            ? _withoutFilter(value)
            : value,
    };
  }

  static String _withoutFilter(String view) {
    try {
      final json = jsonDecode(view);
      return json is Map ? jsonEncode({...json}..remove('filter')) : view;
    } on FormatException {
      return view;
    }
  }

  Future<void> completeOnboarding() async {
    onboardingComplete = true;
    await save();
  }

  Future<void> updateReadingPreferences({
    required double fontScale,
    required bool nightMode,
  }) {
    readingFontScale = _readingFontScale(fontScale);
    readingNightMode = nightMode;
    return save();
  }

  static String _screenshotsTime(Object? value) =>
      value is String && RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(value)
      ? value
      : '03:00';

  Future<void> setScreenshotsOcr(String mode, String time) {
    if (!['off', 'watch', 'schedule', 'both'].contains(mode) ||
        _screenshotsTime(time) != time) {
      throw ArgumentError('Invalid screenshot mode or schedule');
    }
    screenshotsMode = mode;
    screenshotsTime = time;
    return save();
  }

  Future<void> setScreenshotsFolder(String folder) {
    screenshotsFolder = folder;
    return save();
  }

  /// [from]: screenshots taken before it are not sent.
  Future<void> setSendScreenshots(bool on, {DateTime? from}) {
    sendScreenshots = on;
    if (on && from != null) sendScreenshotsFrom = from;
    return save();
  }

  Future<void> allowScreenshotScripts(String scripts) {
    screenshotScripts = scripts;
    return save();
  }

  /// Puts the box [id] online, or none. When it can't be saved nothing goes
  /// online; off is off all the same.
  Future<void> setOnline(String? id) {
    if (id != null && !entries.any((entry) => entry.id == id)) {
      throw StateError('The box is not in the list');
    }
    final before = onlineBox;
    onlineBox = id;
    return _saveOr(() {
      if (id != null && onlineBox == id) onlineBox = before;
    });
  }

  Future<void> addOnlineKey(String id) {
    final before = onlineKeys;
    final next = onlineKeys = {...onlineKeys, id}.toList();
    return _saveOr(() {
      if (identical(onlineKeys, next)) onlineKeys = before;
    });
  }

  Future<void> setPdfPaper(String paper) {
    pdfPaper = paper;
    return save();
  }

  Future<void> setBatteryMode(String mode) {
    batteryMode = mode;
    return save();
  }

  Future<void> setSyncWhen(Map<String, String> paces, DateTime? windowAt) {
    syncPaces = paces;
    syncWindowAt = windowAt;
    return save();
  }

  Future<void> setBoxPageShown() {
    boxPageShown = true;
    return save();
  }

  Future<void> setAutoUpdate(bool enabled) {
    autoUpdate = enabled;
    return save();
  }

  Future<void> markUpdateChecked(DateTime at) {
    updateCheckedAt = at;
    return save();
  }

  Future<void> setThemeMode(String mode) {
    themeMode = mode;
    return save();
  }

  Future<void> updateShelfPrefs(Map<String, String> prefs) {
    shelfPrefs = prefs;
    return save();
  }

  Future<void> setCloud(VaultEntry entry, NextcloudConfig cloud) async {
    await cloud.saveSecret(vaultId: entry.id);
    final index = entries.indexWhere((item) => item.id == entry.id);
    final before = entries[index].cloud;
    entries[index] = entry.copyWith(
      cloud: cloud.withPassword(cloud.password),
      // Another place on a server: the old time says nothing about it.
      forgetCloudSync:
          before?.serverUrl != cloud.serverUrl ||
          before?.username != cloud.username ||
          before?.remoteFolder != cloud.remoteFolder,
    );
    await save();
  }

  final _cloudTimeSavedAt = <String, DateTime>{};

  /// A sync ends every few seconds: the list goes to the disk for it at most
  /// every five minutes, and with any other change.
  Future<void> setCloudSynced(String vaultId, DateTime at) async {
    final index = entries.indexWhere((item) => item.id == vaultId);
    if (index == -1) return;
    entries[index] = entries[index].copyWith(cloudSyncedAt: at);
    final saved = _cloudTimeSavedAt[vaultId];
    if (saved != null && at.difference(saved) < const Duration(minutes: 5)) {
      return;
    }
    _cloudTimeSavedAt[vaultId] = at;
    await save();
  }

  /// Replaces one device's tags; an empty list removes its entry.
  /// When they can't be saved they are not in memory either: the next save
  /// would bring back what the person was told had failed.
  Future<void> setDeviceTags(String nodeId, List<String> tags) async {
    final before = deviceTags;
    final next = {...deviceTags};
    if (tags.isEmpty) {
      next.remove(nodeId);
    } else {
      next[nodeId] = tags;
    }
    deviceTags = next;
    await _saveOr(() {
      if (identical(deviceTags, next)) deviceTags = before;
    });
  }

  /// [save]; when it fails, [takeBack] and the failure.
  Future<void> _saveOr(VoidCallback takeBack) async {
    var saved = false;
    try {
      await save();
      saved = true;
    } finally {
      if (!saved) takeBack();
    }
  }

  /// Adds or replaces an offer (same device, same vault name).
  /// When it can't be saved it is not in the list either: the other device
  /// hears that it was not taken.
  Future<void> addVaultOffer(PendingVaultOffer offer) async {
    final before = vaultOffers;
    vaultOffers = [
      for (final item in vaultOffers)
        if (item.id != offer.id) item,
      offer,
    ];
    await _saveOr(() => vaultOffers = before);
  }

  Future<void> removeVaultOffer(String id) {
    final before = vaultOffers;
    final next = vaultOffers = [
      for (final item in vaultOffers)
        if (item.id != id) item,
    ];
    return _saveOr(() {
      if (identical(vaultOffers, next)) vaultOffers = before;
    });
  }

  /// Pauses or resumes one device's P2P sync in every vault.
  Future<void> setDevicePaused(String nodeId, bool paused) {
    final before = pausedDevices;
    final next = pausedDevices = [
      for (final id in pausedDevices)
        if (id != nodeId) id,
      if (paused) nodeId,
    ];
    return _saveOr(() {
      if (identical(pausedDevices, next)) pausedDevices = before;
    });
  }

  /// Pauses or resumes one vault's P2P sync with all its devices.
  Future<void> setVaultPaused(String vaultId, bool paused) {
    final before = pausedVaults;
    final next = pausedVaults = [
      for (final id in pausedVaults)
        if (id != vaultId) id,
      if (paused) vaultId,
    ];
    return _saveOr(() {
      if (identical(pausedVaults, next)) pausedVaults = before;
    });
  }

  /// Renames a paired device on this one, in every vault it is linked to.
  Future<void> renameDevice(String nodeId, String name) {
    PeerEntry renamed(PeerEntry peer) =>
        peer.nodeId == nodeId ? peer.copyWith(name: name) : peer;
    final before = Map<VaultEntry, VaultEntry>.identity();
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      final source = entry.shareSource;
      entries[i] = entry.copyWith(
        peers: entry.peers.map(renamed).toList(),
        shareRecipients: entry.shareRecipients.map(renamed).toList(),
        shareSource: source == null ? null : renamed(source),
      );
      before[entries[i]] = entry;
    }
    return _saveOr(() {
      for (var i = 0; i < entries.length; i++) {
        entries[i] = before[entries[i]] ?? entries[i];
      }
    });
  }

  static List<String> _strings(Object? json) =>
      json is List ? json.whereType<String>().toList() : const [];

  static Map<String, List<String>> _deviceTags(Object? json) => json is Map
      ? {
          for (final MapEntry(:key, :value) in json.entries)
            if (value is List && value.isNotEmpty)
              '$key': value.whereType<String>().toList(),
        }
      : const {};

  /// A device added or removed counts at once, also when it can't be saved:
  /// the other one knows the pairing, and a removed one must not sync on.
  Future<void> setPeers(String vaultId, List<PeerEntry> peers) async {
    final index = entries.indexWhere((item) => item.id == vaultId);
    if (index < 0) return;
    entries[index] = entries[index].copyWith(peers: peers);
    await save();
  }

  Future<void> setShareRecipients(
    String vaultId,
    List<PeerEntry> recipients,
  ) async {
    final index = entries.indexWhere((item) => item.id == vaultId);
    if (index < 0) return;
    entries[index] = entries[index].copyWith(shareRecipients: recipients);
    await save();
  }

  Future<void> setShareSource(String vaultId, PeerEntry source) async {
    final index = entries.indexWhere((item) => item.id == vaultId);
    if (index < 0) return;
    entries[index] = entries[index].copyWith(shareSource: source);
    await save();
  }

  static const _maxRecentNotes = 30;

  /// Older pages stay in the list while they hold a place in the text: a book
  /// has more chapters than [_maxRecentNotes].
  static const _maxReadingPlaces = 600;

  /// [fallbackProgress] seeds the position when this device has no record of
  /// [path] yet (e.g. the article was read partway on another device).
  Future<void> recordOpen(
    VaultEntry entry,
    String path, {
    double fallbackProgress = 0,
    bool fallbackFinished = false,
  }) async {
    final index = entries.indexWhere((item) => item.id == entry.id);
    if (index == -1) return;
    // Keep the known reading position — reopening a note must not zero it.
    var progress = fallbackProgress;
    var finished = fallbackFinished;
    for (final r in entry.recent) {
      if (r.path == path) {
        progress = r.progress;
        finished = finished || r.finished;
        break;
      }
    }
    final without = entry.recent.where((r) => r.path != path);
    final next = [
      RecentNote(
        path: path,
        openedAt: DateTime.now(),
        progress: progress,
        finished: finished,
      ),
      ...without,
    ];
    entries[index] = entry.copyWith(
      recent: [
        for (final (i, r) in next.take(_maxReadingPlaces).indexed)
          if (i < _maxRecentNotes || r.progress > 0 || r.finished) r,
      ],
    );
    await save();
  }

  Future<void> recordProgress(
    VaultEntry entry,
    String path,
    double progress,
  ) async {
    final index = entries.indexWhere((item) => item.id == entry.id);
    if (index == -1) return;
    entries[index] = entry.copyWith(
      recent: [
        for (final r in entry.recent)
          r.path == path
              ? RecentNote(
                  path: r.path,
                  openedAt: r.openedAt,
                  progress: progress,
                  finished: r.finished,
                )
              : r,
      ],
    );
    await save();
  }

  Future<void> recordSeenArticles(VaultEntry entry, Set<String> ids) async {
    final index = entries.indexWhere((item) => item.id == entry.id);
    if (index == -1) return;
    entries[index] = entries[index].copyWith(
      seenArticles: ids.toList()..sort(),
    );
    await save();
  }

  /// Takes [entry] out of the list. [keepSecret] keeps its saved password, for
  /// a vault that can still be put back (vault_bin.dart).
  Future<void> forget(VaultEntry entry, {bool keepSecret = false}) async {
    if (entry.storageKind == 'android-tree') {
      try {
        await (entry.storage as AndroidTreeVaultStorage).releaseAccess();
      } catch (error) {
        stderr.writeln(
          'Could not release folder access for ${entry.id}: $error',
        );
        unawaited(AppLog.instance?.record('release-access', error, null));
      }
    }
    // Keystore access can fail/hang (macOS keychain entitlement mismatch);
    // an orphaned secret must not block forgetting the vault.
    try {
      if (!keepSecret) {
        await NextcloudConfig.deleteSecret(
          vaultId: entry.id,
        ).timeout(const Duration(seconds: 5));
      }
    } catch (error) {
      stderr.writeln('Could not delete secret for ${entry.id}: $error');
      unawaited(AppLog.instance?.record('delete-secret', error, null));
    }
    entries.removeWhere((item) => item.id == entry.id);
    onlineKeys = [
      for (final id in onlineKeys)
        if (id != entry.id) id,
    ];
    if (onlineBox == entry.id) {
      onlineBox = null;
      onOnlineGone?.call();
    }
    if (activeId == entry.id) {
      _activate(entries.isNotEmpty ? entries.first.id : '');
    }
    await save();
  }

  /// Lists a vault again that was taken out with its password kept.
  Future<VaultEntry> takeBack(VaultEntry entry) async {
    var back = entries.any((other) => other.id == entry.id)
        ? entry.copyWith(id: _freeId(entry.path))
        : entry;
    if (back.cloud case final cloud?) {
      try {
        final secret = await NextcloudConfig.readSecret(
          vaultId: entry.id,
        ).timeout(const Duration(seconds: 5));
        if (secret != null) {
          back = back.copyWith(cloud: cloud.withPassword(secret));
        }
      } on Exception {
        // Without the password the pages still come back.
      }
    }
    entries.add(back);
    if (activeId.isEmpty) _activate(back.id);
    await save();
    return back;
  }

  Future<void> delete(VaultEntry entry) async {
    if (entry.storageKind == 'android-tree') {
      await (entry.storage as AndroidTreeVaultStorage).deleteRoot();
    } else {
      final directory = Directory(entry.path);
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    }
    await forget(entry);
  }

  Future<void> save() {
    final bytes = utf8.encode(
      jsonEncode({
        'version': 3,
        // Where the vaults inside it were (vaultPathInHome).
        'folder': ?anthorumFolder(),
        'active': activeId,
        'deviceId': deviceId,
        'onboardingComplete': onboardingComplete,
        'readingFontScale': readingFontScale,
        'readingNightMode': readingNightMode,
        'themeMode': themeMode,
        'pdfPaper': pdfPaper,
        'batteryMode': batteryMode,
        'autoUpdate': autoUpdate,
        if (updateCheckedAt != null)
          'updateCheckedAt': updateCheckedAt!.toUtc().toIso8601String(),
        'screenshotsMode': screenshotsMode,
        'screenshotsTime': screenshotsTime,
        if (screenshotsFolder != null) 'screenshotsFolder': screenshotsFolder,
        'sendScreenshots': ?sendScreenshots,
        'sendScreenshotsFrom': ?sendScreenshotsFrom?.toUtc().toIso8601String(),
        'screenshotScripts': ?screenshotScripts,
        'onlineBox': ?onlineBox,
        if (onlineKeys.isNotEmpty) 'onlineKeys': onlineKeys,
        'shelfPrefs': shelfPrefs,
        if (deviceTags.isNotEmpty) 'deviceTags': deviceTags,
        if (keepSyncingAsked) 'keepSyncingAsked': true,
        if (boxPageShown) 'boxPageShown': true,
        if (pausedDevices.isNotEmpty) 'pausedDevices': pausedDevices,
        if (pausedVaults.isNotEmpty) 'pausedVaults': pausedVaults,
        if (syncPaces.isNotEmpty) 'syncPaces': syncPaces,
        'syncWindowAt': ?syncWindowAt?.toUtc().toIso8601String(),
        if (vaultOffers.isNotEmpty)
          'vaultOffers': vaultOffers.map((offer) => offer.toJson()).toList(),
        'vaults': entries.map((entry) => entry.toJson()).toList(),
      }),
    );
    final next = _pendingSave
        .catchError((_) {})
        .then((_) => writeFileAtomic(file, bytes));
    _pendingSave = next;
    return next;
  }
}

bool _copyableVaultFile(VaultStorageEntry item) =>
    !item.isDirectory &&
    !item.path.startsWith('_index/') &&
    item.path != VaultLock.path;

Future<void> copyVaultStorage(
  VaultStorage source,
  VaultStorage destination, {
  void Function(int done, int total)? onProgress,
}) async {
  if ((await destination.list()).isNotEmpty) {
    throw StateError('Choose an empty folder for migration');
  }
  final files = (await source.list(
    recursive: true,
  )).where(_copyableVaultFile).toList();
  onProgress?.call(0, files.length);
  var done = 0;
  for (final item in files) {
    validateVaultPath(item.path);
    final bytes = await source.readBytes(item.path);
    // Exact type: subclasses may override writeBytes and must keep it.
    if (destination.runtimeType == LocalVaultStorage) {
      // Raw atomic writes avoid generating new index-dirty metadata during a copy.
      final file = File('${destination.syncIdentity}/${item.path}');
      await writeFileAtomic(file, bytes);
      if (item.modified != null) await file.setLastModified(item.modified!);
    } else {
      await destination.writeBytes(item.path, bytes);
    }
    if (sha256.convert(bytes).toString() != await destination.hash(item.path)) {
      throw StateError('Migration verification failed for ${item.path}');
    }
    onProgress?.call(++done, files.length);
  }
}

Future<void> verifyMatchingVaultStorage(
  VaultStorage source,
  VaultStorage destination,
) async {
  final sourceFiles = (await source.list(
    recursive: true,
  )).where(_copyableVaultFile).map((item) => item.path).toSet();
  final destinationFiles = (await destination.list(
    recursive: true,
  )).where(_copyableVaultFile).map((item) => item.path).toSet();
  if (!destinationFiles.containsAll(sourceFiles)) {
    throw StateError('Selected folder is not the existing box');
  }
  for (final path in sourceFiles) {
    if (await source.hash(path) != await destination.hash(path)) {
      throw StateError('Selected folder differs at $path');
    }
  }
}

/// The folder's own name; the folder Anthorum makes at the first start gets the
/// name a phone gives its first box.
String _name(String path) {
  final folder = path
      .replaceAll(RegExp(r'[/\\]+$'), '')
      .split(RegExp(r'[/\\]'))
      .last;
  return folder == 'Vault' ? 'My notes' : folder;
}

String _id(String path) =>
    base64Url.encode(utf8.encode(path)).replaceAll('=', '');

String _uniqueId(String location, List<VaultEntry> taken) {
  var id = _id(location);
  for (var n = 2; taken.any((entry) => entry.id == id); n++) {
    id = _id('$location#$n');
  }
  return id;
}

double _readingFontScale(Object? value) => value is num && value.isFinite
    ? value.toDouble().clamp(0.8, 2).toDouble()
    : 1;

/// Where a vault is, for a person to read.
String? vaultEntryLocation(VaultEntry? entry) =>
    entry?.treeUri ??
    (entry == null || entry.path.isEmpty ? entry?.name : entry.path);
