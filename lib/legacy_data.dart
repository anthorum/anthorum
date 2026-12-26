import 'dart:io';
import 'dart:isolate';

import 'package:anthorum_core/anthorum_core.dart'
    show AppPaths, applyLegacyMoves, legacyMoves;

import 'package:anthorum_ui/diagnostics/app_log.dart';

/// Renames TyLog's app-data folder to Anthorum's on the first desktop start
/// after the rename. Never deletes data; a failure leaves the old folder as is.
void adoptLegacyData({Map<String, String>? environment, String? os}) {
  final env = environment ?? Platform.environment;
  final platform = os ?? Platform.operatingSystem;
  late final String oldPath;
  late final String newPath;
  if (platform == 'macos') {
    final home = env['HOME'];
    if (home == null) return;
    oldPath = '$home/Library/Application Support/org.tylog.tylog';
    newPath = '$home/Library/Application Support/org.anthorum.app';
  } else if (platform == 'windows') {
    final appData = env['APPDATA'];
    if (appData == null) return;
    oldPath = '$appData/org.tylog/TyLog';
    newPath = '$appData/org.anthorum/Anthorum';
  } else if (platform == 'linux') {
    final home = env['HOME'];
    if (home == null) return;
    final base = env['XDG_DATA_HOME'] ?? '$home/.local/share';
    oldPath = '$base/org.tylog.tylog';
    newPath = '$base/org.anthorum.app';
  } else {
    return;
  }
  try {
    final old = Directory(oldPath);
    final next = Directory(newPath);
    if (!old.existsSync()) return;
    if (next.existsSync()) {
      if (next.listSync().isNotEmpty) return;
      next.deleteSync();
    }
    if (platform == 'windows') {
      Directory('${env['APPDATA']}\\org.anthorum').createSync(recursive: true);
    }
    old.renameSync(newPath);
  } on FileSystemException catch (error, stack) {
    AppLog.recordEarly('earlier-data', error, stack);
    // Start fresh if the legacy directory cannot be moved.
  }
}

/// Moves the old TyLog files outside the vault (`~/.tylog/keys.json`,
/// backups, loose `~/.tylog-*` files, old logs) into the app folders, off the
/// UI isolate. Same moves as `anthorum clean-legacy --apply`; anything it
/// can't move stays where it is. Desktop only: phones never had them.
Future<void> moveLegacyFiles({String? os}) async {
  final platform = os ?? Platform.operatingSystem;
  if (!const {'macos', 'windows', 'linux'}.contains(platform)) return;
  try {
    await Isolate.run(() {
      final paths = AppPaths.resolve();
      if (paths == null) return;
      final moves = legacyMoves(paths);
      if (moves.isEmpty) return;
      applyLegacyMoves(moves, paths);
    });
  } catch (error, stack) {
    AppLog.recordEarly('earlier-files', error, stack);
    // Retried at the next start.
  }
}
