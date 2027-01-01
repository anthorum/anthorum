import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'play_build.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum_ui/desktop.dart';

const _kKeptTextWaits = 'Not written yet: ';

/// Says which pages still wait for the text kept when the app was closed.
String keptTextWaiting(Iterable<String> paths) =>
    '$_kKeptTextWaits${paths.join(', ')}. '
    'The typed text is kept for the next start.';

/// The line shown when [WorkspaceController.syncError] appears.
String syncErrorNotice(String error) =>
    error.startsWith(_kKeptTextWaits) ? error : 'Sync failed: $error';

/// What sync is doing right now, app-wide: the open vault and the closed
/// ones syncing in the background. The desktop tray and the Android sync
/// notification read it.
@immutable
class SyncActivityState {
  const SyncActivityState({
    this.vault,
    this.label,
    this.error,
    this.running = const {},
    this.failed = const {},
  });

  /// The vault the [label] is about; null when nothing syncs.
  final String? vault;

  /// What it is doing, such as "Syncing 40/113".
  final String? label;

  /// The last failure, kept until a sync of that vault succeeds.
  final String? error;

  /// Every vault syncing now, with what it is doing (the dashboard's
  /// activity area lists them all).
  final Map<String, String> running;

  /// Vaults whose last sync failed, with the failure.
  final Map<String, String> failed;

  bool get busy => label != null;

  /// One line for a tray tooltip or a notification.
  String get summary {
    if (label != null) return '$vault · $label';
    if (error != null) return 'Sync needs attention: $error';
    return 'Up to date';
  }

  @override
  bool operator ==(Object other) =>
      other is SyncActivityState &&
      other.vault == vault &&
      other.label == label &&
      other.error == error &&
      mapEquals(other.running, running) &&
      mapEquals(other.failed, failed);

  @override
  int get hashCode => Object.hash(
    vault,
    label,
    error,
    Object.hashAllUnordered(running.entries.map((e) => '${e.key}=${e.value}')),
    Object.hashAllUnordered(failed.keys),
  );
}

class SyncActivity extends ValueNotifier<SyncActivityState> {
  SyncActivity() : super(const SyncActivityState());

  static final instance = SyncActivity();

  final _busy = <String, String>{};
  final _bigFiles = <String>{};
  final _errors = <String, String>{};

  /// [vault] syncs; [label] says how far it is.
  void progress(String vault, String label) {
    _busy[vault] = label;
    _publish(vault);
  }

  /// [vault] finished; [error] is null on success.
  void finished(String vault, {String? error}) {
    _busy.remove(vault);
    if (error == null) {
      _errors.remove(vault);
    } else {
      _errors[vault] = error;
    }
    _publish(vault);
  }

  /// A paired device sends a big file to [vault] or takes one from it. That
  /// device runs the sync, so nothing here reports its progress.
  void bigFile(String vault, {required bool moving}) {
    if (moving ? !_bigFiles.add(vault) : !_bigFiles.remove(vault)) return;
    _publish(vault);
  }

  void _publish(String latest) {
    final running = {
      for (final vault in _bigFiles) vault: 'Syncing a big file',
      ..._busy,
    };
    final vault = running.containsKey(latest)
        ? latest
        : running.keys.lastOrNull ?? latest;
    value = SyncActivityState(
      vault: vault,
      label: running[vault],
      error: _errors.values.lastOrNull,
      running: Map.unmodifiable(running),
      failed: Map.unmodifiable(_errors),
    );
  }
}

/// Android's sync notification, shared by every running sync: the service
/// starts with the first and stops after the last, so a closed vault's sync
/// ending does not take the open vault's notification away. Callers decide
/// when Android needs it (the workspace's `_useForegroundService`). The Google
/// Play build has no such service.
class SyncForeground {
  SyncForeground._();

  static int _holders = 0;

  static Future<void> acquire(String detail) async {
    _holders++;
    await _call(
      () => _holders == 1
          ? AndroidTreeVaultStorage.startSyncForeground(detail: detail)
          : AndroidTreeVaultStorage.updateSyncForeground(detail: detail),
    );
  }

  static Future<void> update(String detail) async {
    if (_holders == 0) return;
    await _call(
      () => AndroidTreeVaultStorage.updateSyncForeground(detail: detail),
    );
  }

  static Future<void> release() async {
    if (_holders == 0) return;
    _holders--;
    if (_holders == 0) {
      await _call(AndroidTreeVaultStorage.stopSyncForeground);
    }
  }

  static Future<void> _call(Future<void> Function() action) async {
    if (playBuild) return;
    try {
      await action();
    } catch (error) {
      // Checkpoints keep a sync resumable if Android refuses the service
      // (for example, started from a background context).
      debugPrint('Android sync foreground service unavailable: $error');
    }
  }
}

/// System notifications on computers when a sync brings changes or fails,
/// as sync apps do. Phones have the ongoing sync notification instead.
class SyncNotices {
  SyncNotices({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static final instance = SyncNotices();

  /// The initialized notifications plugin, set once the app has one.
  FlutterLocalNotificationsPlugin? plugin;

  /// At most one "changes arrived" notice per vault in this time; changes
  /// in between are added to the next one.
  static const quiet = Duration(minutes: 10);

  final DateTime Function() _now;
  final _lastChanges = <String, DateTime>{};
  final _unreported = <String, int>{};
  final _lastError = <String, String>{};
  final _waiting = <String>{};

  static bool get platformSupported => isDesktopPlatform;

  static const _firstId = 7300;
  static const _idMask = 0x3ff;

  /// Whether a notification with [id] is one of these notices.
  static bool owns(int id) => id >= _firstId && id <= _firstId + _idMask;

  /// The notice for one finished sync of [vault], or null when there is
  /// nothing worth interrupting for. [stillWaits]: a big sync with another
  /// device or server waits, which was said already. Pure, for tests.
  ({int id, String title, String body})? noticeFor({
    required String vaultId,
    required String vault,
    String? source,
    int received = 0,
    int conflicts = 0,
    bool waits = false,
    bool stillWaits = false,
    String? error,
  }) {
    final id = _firstId + (vaultId.hashCode & _idMask);
    if (error != null) {
      if (_lastError[vaultId] == error) return null;
      _lastError[vaultId] = error;
      return (id: id, title: 'Sync failed: $vault', body: error);
    }
    if (waits) {
      // Said once: every sync until the answer ends the same way.
      if (!_waiting.add(vaultId)) return null;
      return (
        id: id,
        title: '$vault: a big sync waits for you',
        body: 'Open the Sync screen to see what would change.',
      );
    }
    if (!stillWaits) _waiting.remove(vaultId);
    _lastError.remove(vaultId);
    if (conflicts > 0) {
      return (
        id: id,
        title:
            '$vault: ${conflicts == 1 ? '1 conflict' : '$conflicts conflicts'}',
        body: 'Open the Sync screen to choose which version to keep.',
      );
    }
    if (received <= 0) return null;
    final total = (_unreported[vaultId] ?? 0) + received;
    final last = _lastChanges[vaultId];
    if (last != null && _now().difference(last) < quiet) {
      _unreported[vaultId] = total;
      return null;
    }
    _unreported.remove(vaultId);
    _lastChanges[vaultId] = _now();
    return (
      id: id,
      title: vault,
      body:
          '${total == 1 ? '1 change' : '$total changes'} arrived'
          '${source == null ? '' : ' from $source'}',
    );
  }

  Future<void> syncFinished({
    required String vaultId,
    required String vault,
    String? source,
    int received = 0,
    int conflicts = 0,
    bool waits = false,
    bool stillWaits = false,
    String? error,
  }) async {
    final notice = noticeFor(
      vaultId: vaultId,
      vault: vault,
      source: source,
      received: received,
      conflicts: conflicts,
      waits: waits,
      stillWaits: stillWaits,
      error: error,
    );
    final ready = plugin;
    if (notice == null || ready == null || !platformSupported) return;
    try {
      await ready.show(
        id: notice.id,
        title: notice.title,
        body: notice.body,
        notificationDetails: const NotificationDetails(
          macOS: DarwinNotificationDetails(presentSound: false),
          linux: LinuxNotificationDetails(),
          windows: WindowsNotificationDetails(),
        ),
      );
    } catch (error) {
      debugPrint('Sync notification failed: $error');
    }
  }
}
