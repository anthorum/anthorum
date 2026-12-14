part of '../app_mobile.dart';

extension _UpdateFlow on _HomeScreenState {
  /// Android: the daily automatic check, when it is on and due. Quiet unless
  /// a newer release exists.
  Future<void> _autoCheckAndroidUpdate() async {
    final registry = vaultRegistry;
    if (_autoUpdateRunning || registry == null || !registry.autoUpdate) return;
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    if (!apk_updater.updateCheckDue(registry.updateCheckedAt, DateTime.now())) {
      return;
    }
    _autoUpdateRunning = true;
    try {
      _androidSelfUpdatable = await apk_updater.androidSelfUpdatable();
      if (!_androidSelfUpdatable) return;
      await _checkForUpdates(silent: true);
    } finally {
      _autoUpdateRunning = false;
    }
  }

  /// Checks GitHub Releases for a newer build (macOS, the Windows launcher,
  /// Android). When [silent], stays quiet unless an update exists (the
  /// automatic check); otherwise it also reports "up to date"/errors (the
  /// Settings button).
  Future<void> _checkForUpdates({required bool silent}) async {
    final result = await updater.checkForUpdate();
    if (!result.failed && Platform.isAndroid) {
      unawaited(
        vaultRegistry?.markUpdateChecked(DateTime.now()) ?? Future.value(),
      );
    }
    if (!mounted) return;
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
    final progress = ValueNotifier<double>(0);
    if (!mounted) return;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => AlertDialog(
          title: const Text('Downloading update…'),
          content: ValueListenableBuilder<double>(
            valueListenable: progress,
            builder: (_, value, _) =>
                LinearProgressIndicator(value: value == 0 ? null : value),
          ),
        ),
      ),
    );
    String? failure;
    try {
      await apk_updater.downloadAndInstallApk(
        update,
        directory: await getTemporaryDirectory(),
        onProgress: (p) => progress.value = p,
      );
    } on apk_updater.ApkRejected catch (error) {
      failure = error.toString();
    } on updater.UpdateNotVerified {
      failure = 'Update failed its checksum and was deleted';
    } on Exception {
      failure = "Couldn't download the update";
    } finally {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
      progress.dispose();
    }
    if (failure != null && mounted) showSnack(context, failure);
  }

  /// Downloads and applies [update] behind a progress dialog. On success the app
  /// quits and relaunches itself; on a non-writable location it falls back to
  /// opening the release page for a manual install.
  Future<void> _applyUpdate(updater.UpdateInfo update) async {
    final progress = ValueNotifier<double>(0);
    if (!mounted) return;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => AlertDialog(
          title: const Text('Updating…'),
          content: ValueListenableBuilder<double>(
            valueListenable: progress,
            builder: (_, value, _) =>
                LinearProgressIndicator(value: value == 0 ? null : value),
          ),
        ),
      ),
    );
    try {
      // On success this never returns — the process exits and relaunches.
      await updater.downloadAndApply(
        update,
        onProgress: (p) => progress.value = p,
      );
    } on updater.UpdateNotWritable {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        showSnack(
          context,
          "Can't replace the app here — opening the release page",
        );
        _openUrl(update.htmlUrl);
      }
    } on Exception {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        showSnack(context, 'Update failed — opening the release page');
        _openUrl(update.htmlUrl);
      }
    } finally {
      progress.dispose();
    }
  }
}
