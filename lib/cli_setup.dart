import 'dart:isolate';

import 'package:anthorum_core/anthorum_core.dart'
    show AppPaths, bundledCliDir, putCliOnPath, syncBundledCli, CliSync;

import 'anthorum_home.dart';
import 'diagnostics/app_log.dart';

/// Copies the command-line tool from the app bundle into `System/bin` and
/// makes `anthorum` a terminal command (docs/app-folders.md → Command line).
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
  try {
    final result = await Isolate.run(() {
      final sync = syncBundledCli(bundled: bundled, bin: bin);
      if (sync == CliSync.failed) return 'copy failed';
      putCliOnPath(bin: bin, home: home);
      return sync.name;
    });
    if (result == 'copy failed') {
      await AppLog.instance?.record('cli', result, null);
    }
  } catch (error, stack) {
    await AppLog.instance?.record('cli', error, stack);
  }
}
