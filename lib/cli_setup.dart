import 'dart:io';
import 'dart:isolate';

import 'package:anthorum_core/anthorum_core.dart'
    show
        AppPaths,
        bundledCliDir,
        installLinuxThumbnailer,
        installWindowsShell,
        putCliOnPath,
        syncBundledCli,
        CliSync;

import 'package:anthorum_ui/anthorum_home.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';

/// Copies the command-line tool from the app bundle into `System/bin` and
/// makes `anthorum` a terminal command (docs/app-folders.md → Command line);
/// also sets up note thumbnails on Linux and Windows, and the Explorer
/// preview pane (→ File previews).
/// Desktop app only; runs off the UI thread once the Anthorum folder is
/// settled. A development run has no bundled CLI and does nothing.
Future<void> installBundledCli() async {
  if (!AnthorumHome.active) return;
  await appSupportDirectory();
  final bundled = bundledCliDir();
  if (bundled == null) return;
  final paths = AppPaths.current();
  final bin = paths.bin;
  final home = paths.home;
  final linux = Platform.isLinux;
  final windows = Platform.isWindows;
  final shell = paths.join(paths.support, 'shell');
  final xdg = Platform.environment['XDG_DATA_HOME']?.trim() ?? '';
  final dataHome = xdg.isNotEmpty ? xdg : '$home/.local/share';
  try {
    final result = await Isolate.run(() {
      final sync = syncBundledCli(bundled: bundled, bin: bin);
      if (sync == CliSync.failed) return 'copy failed';
      putCliOnPath(bin: bin, home: home);
      if (linux) {
        installLinuxThumbnailer(bin: bin, dataHome: dataHome);
      }
      if (windows) {
        installWindowsShell(bin: bin, shell: shell);
      }
      return sync.name;
    });
    if (result == 'copy failed') {
      await AppLog.instance?.record('cli', result, null);
    }
  } catch (error, stack) {
    await AppLog.instance?.record('cli', error, stack);
  }
}
