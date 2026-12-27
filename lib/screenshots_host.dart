import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart' show AppPaths;
import 'package:anthorum_core/storage.dart';

import 'ai/ai_settings.dart';
import 'ai/api_keys.dart';
import 'nextcloud_sync.dart' show NextcloudConfig;
import 'screenshots_ocr.dart';
import 'screenshots_pull.dart';
import 'vault_registry.dart' show VaultRegistry;
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/vault_storage.dart' show userHome;

/// Gives this Mac's agents the mode and time the synced settings want, and
/// tells the settings what it runs when they want nothing yet.
Future<void> applyWantedScreenshots(
  VaultStorage storage,
  VaultRegistry registry,
  String vaultPath, {
  String? home,
  Future<void> Function(
        String vault,
        String mode,
        String time, {
        String? scriptsDir,
      })
      configure =
      configureScreenshotsOcr,
}) async {
  final ai = await readAiSettings(storage);
  // The agents find a server's key under its address.
  try {
    await claimOldApiKeys([
      for (final c in ai.connections) (id: c.id, url: c.url),
    ]);
  } on Object catch (error, stack) {
    // Tried again at the next pass; the settings do not wait for it.
    unawaited(AppLog.instance?.record('move the AI keys', error, stack));
  }
  final task = ai.screenshots;
  Future<void> apply(String mode, String time) async {
    await configure(
      vaultPath,
      mode,
      time,
      scriptsDir: registry.screenshotsFolder,
    );
    await registry.setScreenshotsOcr(mode, time);
  }

  if (task.host != null &&
      task.host!.trim().toLowerCase() != aiDeviceName().toLowerCase()) {
    // Another device processes screenshots: stop this Mac's agents.
    if (registry.screenshotsMode != 'off') {
      await apply('off', registry.screenshotsTime);
    }
    return;
  }
  final publish = screenshotsToPublish(
    task.mode,
    await installedScreenshotMode(home: home),
    registry.screenshotsTime,
  );
  if (publish != null) {
    // Read again: a server may have been added while the agents were asked.
    final now = await readAiSettings(storage);
    if (now.screenshots.mode != task.mode) return;
    await writeAiSettings(
      storage,
      now.copyWith(
        screenshots: now.screenshots.copyWith(
          mode: publish.$1,
          time: publish.$2,
        ),
      ),
      device: registry.deviceId,
      deviceName: aiDeviceName(),
    );
    return;
  }
  final time = task.time ?? registry.screenshotsTime;
  if (screenshotsNeedApply(
        task.mode,
        task.time,
        registry.screenshotsMode,
        registry.screenshotsTime,
      ) ||
      task.mode == registry.screenshotsMode &&
          await screenshotAgentsOutdated(home: home)) {
    await apply(task.mode!, time);
  }
}

/// A desktop's part in reading screenshots: sends its own new ones to the
/// inbox (`InstantUpload/Screenshots`) and, as the host named in `ai.json`,
/// pulls the inbox and runs the scripts. Both wait for a yes given on this
/// device; the answer never syncs.
class ScreenshotsHost {
  ScreenshotsHost({
    this.home,
    this.logs,
    this.sources,
    this.send = sendOwnScreenshots,
    this.process = pullAndProcessScreenshots,
    this.isMac,
  });

  final String? home, logs;
  final Future<List<ScreenshotSource>> Function()? sources;
  final Future<List<String>> Function({
    NextcloudConfig? config,
    Directory? clientFolder,
    required List<ScreenshotSource> sources,
    required DateTime since,
  })
  send;
  final Future<ScreenshotsPullResult?> Function({
    required NextcloudConfig config,
    required String vault,
    required String folder,
    required Future<bool> Function(String scripts) allowed,
    DateTime? imagesSince,
    bool runAnyway,
  })
  process;
  final bool? isMac;

  bool _busy = false;
  bool _pulledOnce = false;

  /// Asked once per start: a closed question comes back at the next one.
  bool _askedSend = false;
  String? _askedScripts;

  /// One pass. [askSend] and [askScripts] put the question on the screen and
  /// return null when it was closed without an answer.
  Future<void> pass({
    required VaultStorage? storage,
    required String? vaultPath,
    required NextcloudConfig? cloud,
    required VaultRegistry registry,
    required Future<bool?> Function(bool sentBefore) askSend,
    required Future<bool?> Function(String folder) askScripts,
  }) async {
    if (_busy) return;
    _log('pass');
    if (storage == null || vaultPath == null) {
      _log('no local vault open');
      return;
    }
    _busy = true;
    try {
      final mac = isMac ?? Platform.isMacOS;
      final home = this.home ?? userHome()!;
      final inbox =
          registry.screenshotsFolder ?? defaultScreenshotsFolder(home);
      final login = cloud != null && cloud.isReady && !cloud.isWebDav
          ? cloud
          : null;
      Map<String, Object?>? status;
      try {
        final text = await storage.readText('_system/screenshots/status.json');
        status = (jsonDecode(text) as Map).cast<String, Object?>();
      } catch (_) {}
      final since = screenshotsPullSince(status);
      final task = (await readAiSettings(storage)).screenshots;
      // This device's own screenshots go to the inbox first, so the host's
      // pull (here or on another PC) processes them with the phone's. No
      // processing run recorded yet, or reading is off: nothing is sent.
      final client = mac ? Directory(inbox) : null;
      if (since != null &&
          task.mode != 'off' &&
          (login != null || (client?.existsSync() ?? false)) &&
          await _maySend(registry, askSend)) {
        final from = registry.sendScreenshotsFrom;
        final sent = await send(
          config: login,
          // The Mac's Nextcloud client uploads its local copy of the inbox.
          clientFolder: client,
          sources: [
            for (final s in await (sources ?? () => _nativeSources(home))())
              if (!s.dir.absolute.path.startsWith(inbox)) s,
          ],
          since: from != null && from.isAfter(since) ? from : since,
        );
        if (sent.isNotEmpty) _log('sent ${sent.length} own');
      }
      if (mac) return;
      if (!screenshotsHostIsHere(task.host, task.mode, aiDeviceName())) {
        _log('not the screenshots host (${task.host} vs ${aiDeviceName()})');
        return;
      }
      // The open vault's own login (the registry entry the sync uses).
      if (login == null) {
        _log('no Nextcloud login for this vault');
        return;
      }
      final result = await process(
        config: login,
        vault: vaultPath,
        folder: inbox,
        imagesSince: since,
        runAnyway: !_pulledOnce,
        allowed: (scripts) async {
          if (registry.screenshotScripts == scripts) return true;
          if (_askedScripts == scripts) return false;
          _askedScripts = scripts;
          if (await askScripts(inbox) != true) return false;
          await registry.allowScreenshotScripts(scripts);
          return true;
        },
      );
      _pulledOnce = result != null;
      _log(
        result == null
            ? 'pulled; scripts missing or not allowed, nothing run'
            : 'listed ${result.listed}, downloaded ${result.downloaded.length}',
      );
    } catch (error) {
      // Retried at the next pass.
      _log('failed: $error');
    } finally {
      _busy = false;
    }
  }

  Future<bool> _maySend(
    VaultRegistry registry,
    Future<bool?> Function(bool sentBefore) ask,
  ) async {
    if (registry.sendScreenshots case final answer?) return answer;
    if (_askedSend) return false;
    _askedSend = true;
    final before = _sentBefore();
    final answer = await ask(before);
    if (answer == null) return false;
    // Where it ran before the question existed, the days in between go too.
    await registry.setSendScreenshots(
      answer,
      from: before ? null : DateTime.now(),
    );
    return answer;
  }

  /// Versions before this question sent without asking, and logged it.
  bool _sentBefore() {
    try {
      return RegExp(
        r' sent \d+ own$',
        multiLine: true,
      ).hasMatch(_logFile!.readAsStringSync());
    } catch (_) {
      return false;
    }
  }

  // Per machine, in the OS log folder, not in the synced vault.
  File? get _logFile {
    final logs = this.logs ?? AppPaths.resolve()?.logs;
    return logs == null ? null : File('$logs/screenshots-pull.log');
  }

  void _log(String line) {
    final log = _logFile;
    if (log == null) return;
    try {
      log.parent.createSync(recursive: true);
      if (log.existsSync() && log.lengthSync() > 1 << 20) log.deleteSync();
      log.writeAsStringSync(
        '${DateTime.now().toUtc().toIso8601String()} $line\n',
        mode: FileMode.append,
      );
    } catch (_) {}
  }
}

Future<List<ScreenshotSource>> _nativeSources(String home) async {
  String? macLocation;
  if (Platform.isMacOS) {
    try {
      final read = await Process.run('defaults', [
        'read',
        'com.apple.screencapture',
        'location',
      ]);
      if (read.exitCode == 0) macLocation = '${read.stdout}'.trim();
    } catch (_) {}
  }
  String? xdgPictures;
  String? xfceDir;
  if (Platform.isLinux) {
    try {
      xdgPictures = xdgPicturesDir(
        await File('$home/.config/user-dirs.dirs').readAsString(),
      );
    } catch (_) {}
    try {
      xfceDir = xfceScreenshotDir(
        await File('$home/.config/xfce4/xfce4-screenshooter').readAsString(),
      );
    } catch (_) {}
  }
  return nativeScreenshotSources(
    home,
    os: Platform.operatingSystem,
    macLocation: macLocation,
    xdgPictures: xdgPictures,
    xfceDir: xfceDir,
  );
}
