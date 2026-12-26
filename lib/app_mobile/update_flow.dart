import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../android_updater.dart' as apk_updater;
import '../desktop_updater.dart' as updater;
import '../ds/progress_dialog.dart';
import '../ds/snack.dart';
import '../widgets/update_available_dialog.dart';
import 'home_flow.dart';

/// What [UpdateFlow] needs from the home screen besides [HomeHost].
abstract interface class UpdateHost implements HomeHost {
  void openUrl(String url);
}

/// Looks for a newer version of the app and offers it.
class UpdateFlow extends HomeFlow<UpdateHost> {
  UpdateFlow(super.home);

  /// An automatic Android update check (or its dialog) is running.
  bool _autoUpdateRunning = false;

  /// This is the Android release build, which the GitHub APK updates.
  bool androidSelfUpdatable = false;

  /// Android: the daily automatic check, when it is on and due. Quiet unless
  /// a newer release exists.
  Future<void> autoCheckAndroidUpdate() async {
    final registry = vaultRegistry;
    if (_autoUpdateRunning || registry == null || !registry.autoUpdate) return;
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    if (!apk_updater.updateCheckDue(registry.updateCheckedAt, DateTime.now())) {
      return;
    }
    _autoUpdateRunning = true;
    try {
      androidSelfUpdatable = await apk_updater.androidSelfUpdatable();
      if (!androidSelfUpdatable) return;
      await checkForUpdates(silent: true);
    } finally {
      _autoUpdateRunning = false;
    }
  }

  /// Checks GitHub Releases for a newer build (macOS, the Windows launcher,
  /// Android). When [silent], stays quiet unless an update exists (the
  /// automatic check); otherwise it also reports "up to date"/errors (the
  /// Settings button).
  Future<void> checkForUpdates({required bool silent}) async {
    final result = await updater.checkForUpdate();
    if (!result.failed && Platform.isAndroid) {
      unawaited(
        vaultRegistry?.markUpdateChecked(DateTime.now()) ?? Future.value(),
      );
    }
    if (!context.mounted) return;
    final info = result.info;
    if (info == null) {
      // Distinguish a real failure from "already current" so the manual check
      // doesn't falsely claim you're up to date when the network call failed.
      if (!silent) {
        showSnack(
          context,
          result.failed ? "Couldn't check for updates" : "You're up to date",
        );
      }
      return;
    }
    final update = info;
    final go = await showDialog<bool>(
      context: context,
      builder: (_) => UpdateAvailableDialog(
        version: update.version,
        notes: update.notes,
        action: Platform.isAndroid ? 'Install' : 'Update & restart',
      ),
    );
    if (go != true) return;
    if (Platform.isAndroid) {
      await _installAndroidUpdate(update);
    } else {
      await _applyUpdate(update);
    }
  }

  /// Android: downloads and checks the APK behind a progress dialog, then the
  /// system asks to install it (Android never installs silently).
  Future<void> _installAndroidUpdate(updater.UpdateInfo update) async {
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await withProgress(
        context,
        'Downloading update…',
        (progress) async => apk_updater.downloadAndInstallApk(
          update,
          directory: await getTemporaryDirectory(),
          onProgress: (p) => progress.say('', done: p),
        ),
      );
    } on apk_updater.ApkRejected catch (error) {
      if (context.mounted) showSnack(context, error.toString());
    } on updater.UpdateNotVerified {
      if (context.mounted) showSnack(context, _updateDamaged);
    } on Exception catch (error, stack) {
      showError(messenger, 'download the update', error, stack: stack);
    }
  }

  /// Downloads and applies [update] behind a progress dialog. On success the app
  /// quits and relaunches itself; on a non-writable location it falls back to
  /// opening the release page for a manual install.
  Future<void> _applyUpdate(updater.UpdateInfo update) async {
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      // On success this never returns — the process exits and relaunches.
      await withProgress(
        context,
        'Updating…',
        (progress) => updater.downloadAndApply(
          update,
          onProgress: (p) => progress.say('', done: p),
        ),
      );
    } on updater.UpdateNotVerified {
      // Not the release page: the same download would come from there.
      if (context.mounted) showSnack(context, _updateDamaged);
    } on updater.UpdateNotWritable {
      if (context.mounted) {
        showSnack(
          context,
          "Can't replace the app here — opening the release page",
        );
      }
      home.openUrl(update.htmlUrl);
    } on Exception catch (error, stack) {
      showError(messenger, 'update the app', error, stack: stack);
      home.openUrl(update.htmlUrl);
    }
  }
}

const _updateDamaged =
    'The download did not match the published release and was deleted. '
    'Nothing was changed. Try again later.';
