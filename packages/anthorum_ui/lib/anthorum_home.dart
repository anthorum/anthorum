import 'dart:async';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show
        AppPaths,
        LocalVaultStorage,
        NewerVaultFormat,
        VaultStorageKind,
        inspectVaultStorage,
        adoptPreviousSupport,
        homeFolderInUse,
        readHomePointer,
        writeHomePointer;
import 'package:path_provider/path_provider.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'diagnostics/app_log.dart';
import 'desktop.dart';

/// The one Anthorum folder on a computer (docs/app-folders.md): settings,
/// database, backups and logs in `System`, the first vault in `Vault`.
/// Copying the folder is a full backup; phones keep the system's folders.
///
/// [prepareAnthorumHome] runs first thing in `main`: it points Flutter's
/// app-support and cache folders into `System`, so plugins that store files
/// follow. On a computer that has never chosen a folder, [homeChoicePending]
/// stays true until the start page calls [settleAnthorumHome]; until
/// then [appSupportDirectory] waits, so nothing is written in the wrong place.
abstract final class AnthorumHome {
  static final _ready = Completer<void>();
  static var _active = false;
  static var _pending = false;

  /// Whether this computer uses the Anthorum folder (desktop app only; tests
  /// and phones keep Flutter's folders).
  static bool get active => _active;

  /// True until the person has picked where the Anthorum folder goes.
  static bool get homeChoicePending => _pending;

  /// What to tell the person when earlier settings could not all be moved in.
  static String? get moveWarning => _moveWarning;
  static String? _moveWarning;

  /// The folder offered first: `Documents/Anthorum`.
  static String get defaultFolder =>
      AppPaths.resolve(
        environment: Platform.environment,
        os: Platform.operatingSystem,
      )?.anthorum ??
      AppPaths.current().anthorum;
}

void prepareAnthorumHome() {
  if (!isDesktopPlatform) {
    AnthorumHome._ready.complete();
    return;
  }
  AnthorumHome._active = true;
  PathProviderPlatform.instance = _HomePathProvider(
    PathProviderPlatform.instance,
  );
  final env = Platform.environment['ANTHORUM_HOME']?.trim() ?? '';
  final chosen =
      env.isNotEmpty ||
      readHomePointer() != null ||
      homeFolderInUse(AppPaths.current().support);
  if (chosen) {
    unawaited(_finish());
  } else {
    AnthorumHome._pending = true;
  }
}

/// Uses [folder] as the Anthorum folder (null: the default), moves the old
/// app state into it and lets [appSupportDirectory] callers go on.
Future<void> settleAnthorumHome(String? folder) async {
  final normalized = folder == null || folder == AnthorumHome.defaultFolder
      ? null
      : folder;
  writeHomePointer(normalized);
  AnthorumHome._pending = false;
  await _finish();
}

Future<void> _finish() async {
  // The app still starts; the move is tried again next time.
  try {
    final paths = AppPaths.current();
    await Directory(paths.support).create(recursive: true);
    final documents = await _documents();
    final report = adoptPreviousSupport(paths, documents: documents);
    // A file that System already has stays in the old place for good.
    final kept = [
      for (final line in report)
        if (line.startsWith('kept ') && !line.endsWith(': target exists')) line,
    ];
    if (kept.isNotEmpty) _notMoved(kept.join('\n'));
  } catch (error, stack) {
    _notMoved(error, stack);
  }
  if (!AnthorumHome._ready.isCompleted) AnthorumHome._ready.complete();
}

void _notMoved(Object error, [StackTrace? stack]) {
  AppLog.recordEarly('earlier-settings', error, stack);
  AnthorumHome._moveWarning =
      'Some earlier settings could not be moved into the Anthorum folder. '
      'They are still in the old place. Restart Anthorum to try again.';
}

Future<String?> _documents() async {
  try {
    return (await getApplicationDocumentsDirectory()).path;
  } catch (_) {
    return null;
  }
}

/// What [picked] holds for someone who already has notes: a whole Anthorum
/// folder ([home]: settings and first vault, as copied from another computer)
/// or one vault ([notes]). Both null when it is neither.
Future<({String? home, String? notes})> findNotesFolder(String picked) async {
  Future<bool> isVault(String path) async {
    if (!await Directory(path).exists()) return false;
    try {
      final found = await inspectVaultStorage(
        LocalVaultStorage(Directory(path)),
      );
      return found.kind == VaultStorageKind.validVault;
    } on NewerVaultFormat {
      // Theirs all the same: opening it says what to do.
      return true;
    }
  }

  if (await isVault(picked)) return (home: null, notes: picked);
  final sep = Platform.pathSeparator;
  if (await isVault('$picked${sep}Vault')) {
    return await Directory('$picked${sep}System').exists()
        ? (home: picked, notes: null)
        : (home: null, notes: '$picked${sep}Vault');
  }
  return (home: null, notes: null);
}

/// Flutter's app-support folder, once the Anthorum folder is settled.
Future<Directory> appSupportDirectory() async {
  await AnthorumHome._ready.future;
  return getApplicationSupportDirectory();
}

/// Where `vaults.json` lives: `System` on a computer, Documents on a phone.
Future<Directory> registryDirectory() async => AnthorumHome.active
    ? appSupportDirectory()
    : getApplicationDocumentsDirectory();

class _HomePathProvider extends PathProviderPlatform {
  _HomePathProvider(this._base);

  final PathProviderPlatform _base;

  Future<String> _ensure(String path) async {
    await Directory(path).create(recursive: true);
    return path;
  }

  // Both wait for the first-start choice: a plugin or the database asking
  // early must not create `System` (and an empty database) in the default
  // folder before the person has picked one (0.43.0 bug).
  @override
  Future<String?> getApplicationSupportPath() async {
    await AnthorumHome._ready.future;
    return _ensure(AppPaths.current().support);
  }

  @override
  Future<String?> getApplicationCachePath() async {
    await AnthorumHome._ready.future;
    return _ensure(AppPaths.current().cache);
  }

  @override
  Future<String?> getTemporaryPath() => _base.getTemporaryPath();

  @override
  Future<String?> getLibraryPath() => _base.getLibraryPath();

  @override
  Future<String?> getApplicationDocumentsPath() async {
    final path = await _base.getApplicationDocumentsPath();
    final home = Platform.environment['HOME'] ?? '';
    // A small Linux without xdg-user-dirs names no Documents folder.
    return (path ?? '').isEmpty && Platform.isLinux && home.isNotEmpty
        ? '$home/Documents'
        : path;
  }

  @override
  Future<String?> getExternalStoragePath() => _base.getExternalStoragePath();

  @override
  Future<List<String>?> getExternalCachePaths() =>
      _base.getExternalCachePaths();

  @override
  Future<List<String>?> getExternalStoragePaths({StorageDirectory? type}) =>
      _base.getExternalStoragePaths(type: type);

  @override
  Future<String?> getDownloadsPath() => _base.getDownloadsPath();
}
