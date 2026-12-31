import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';

import 'app_mobile.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'diagnostics/error_reports.dart';
import 'diagnostics/exits.dart';
import 'diagnostics/jank_monitor.dart';
import 'diagnostics/startup_trace.dart';
// Not used by the UI: pulls vaultServiceMain into the compiled program so the
// background engine's entrypoint lookup can find it. @pragma alone cannot save
// a function in a file the import graph never reaches.
// ignore: unused_import
import 'vault_service.dart';
import 'open_requests.dart';
import 'package:anthorum_ui/anthorum_home.dart';
import 'cli_setup.dart';
import 'legacy_data.dart';
import 'widgets/fold_store.dart';
import 'package:anthorum_ui/widgets/picture_split.dart';
export 'app_mobile.dart';

void main([List<String> arguments = const []]) {
  startupClock.start();
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb) {
    adoptLegacyData();
    prepareAnthorumHome();
    unawaited(appSupportDirectory().then((_) => moveLegacyFiles()));
    unawaited(installBundledCli());
  }
  // A double-clicked .anthorumshare (docs/sharing.md); opened once a vault is.
  unawaited(OpenRequests.instance.start(arguments));
  // Thousands of screenshot thumbnails: the default 100 MB / 1000-image cache
  // (keyed by each file's full bytes) grew a phone past 800 MB while scrolling.
  PaintingBinding.instance.imageCache
    ..maximumSizeBytes = 32 << 20
    ..maximumSize = 200;
  if (Platform.isWindows) {
    JustAudioMediaKit.ensureInitialized(
      windows: true,
      linux: false,
      macOS: false,
      iOS: false,
      android: false,
    );
  }
  startJankMonitor();
  final reports = ErrorReports.instance;
  startupListener = reports.started;
  reports
    ..device = readDevice
    ..exits = readExits;
  unawaited(reports.start(appSupportDirectory(), appVersion()));
  // Notes the day of a new version's first run, for Settings > About.
  unawaited(
    Future(
      () async =>
          installedDay(await appSupportDirectory(), await appVersion()),
    ).then((_) {}, onError: (_) {}),
  );
  // Errors before the folder resolves keep only the default reporting.
  unawaited(
    appSupportDirectory().then(
      (dir) => installAppLog(File('${dir.path}/app_log.jsonl')),
      onError: (_) {},
    ),
  );
  // ponytail: loaded off the startup path; a picture built before it lands
  // shows unfolded until its note is opened again.
  unawaited(
    appSupportDirectory()
        .then((dir) => FoldStore.open(File('${dir.path}/fold_state.json')))
        .then((store) => FoldStore.instance = store, onError: (_) => null),
  );
  unawaited(
    appSupportDirectory().then(
      (dir) => PictureSplitLayout.load(File('${dir.path}/picture_split.json')),
      onError: (_) {},
    ),
  );
  runApp(const AnthorumApp(onDevice: true));
}
