import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'package:anthorum_core/maintenance.dart';
import 'package:anthorum_core/storage.dart' show readVaultFormat, vaultFormat;
import 'package:anthorum_ui/diagnostics/app_log.dart';

import 'diagnostics/error_reports.dart';

import 'nextcloud_sync.dart';
import 'sync_review.dart';
import 'sync_when.dart';
import 'scanner.dart';
import 'vault.dart';
import 'vault_lock.dart';
import 'vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';

/// Headless entrypoint: one closed-app sync+reindex pass, then exit.
///
/// Hosted by `VaultSyncWorker` (Android) in its own FlutterEngine — no UI, no
/// SendPorts, a fresh root isolate — so unlike [vaultWorkerMain] it takes no
/// arguments and reconstructs everything from persisted state. The engine's
/// plugins (path_provider, flutter_secure_storage, the SafBridge channel) are
/// registered by the host before this runs.
///
/// Deliberately conservative: it takes the vault lock or leaves, honours the
/// per-path conflict protection like the UI, and never calls
/// `ensureCreated()` — a background pass must not up/downgrade the vault's
/// managed Typst files.
/// How long a single background run may take before the platform kills it.
///
/// Must stay in step with `VaultSyncWorker.TIMEOUT_MILLIS`; the test in
/// `test/vault/vault_lock_test.dart` pins the two together, because nothing else
/// stops one constant in Kotlin and one in Dart drifting apart — which is
/// precisely how a lock outlived the process holding it.
const backgroundRunBudget = Duration(minutes: 9);

@pragma('vm:entry-point')
Future<void> vaultServiceMain([List<String> args = const []]) async {
  WidgetsFlutterBinding.ensureInitialized();
  var success = false;
  try {
    final deadline = args.isEmpty
        ? DateTime.now().add(backgroundRunBudget)
        : DateTime.fromMillisecondsSinceEpoch(int.parse(args.single));
    if (DateTime.now().isBefore(deadline)) await _runOnce(deadline);
    success = true;
  } catch (error, stack) {
    debugPrint('vaultServiceMain failed: $error');
    try {
      await recordBackgroundFailure(
        // Not appSupportDirectory: it waits for the app's own start.
        await getApplicationSupportDirectory(),
        error,
        stack,
      );
    } catch (failure) {
      debugPrint('No log of it: $failure');
    }
  } finally {
    // Always tell the host we are done — a swallowed error must not leave the
    // worker waiting out its timeout.
    try {
      await AndroidTreeVaultStorage.channel.invokeMethod<void>(
        'backgroundDone',
        success,
      );
    } catch (_) {}
  }
}

Future<void> _runOnce(DateTime deadline) async {
  final registry = await VaultRegistry.load();
  if (registry.entries.isEmpty) return;
  final entry = registry.active;
  final cloud = entry.cloud;
  if (cloud == null || !cloud.isReady) return;
  final when = SyncWhen.instance..start(paces: registry.syncPaces);
  // Only the kind of connection is asked here; the trace says when it synced.
  when.stop();
  await when.follow();
  final pace = when.pace;
  if (!when.known || pace == SyncPace.asked) return;
  final storage = entry.storage;
  final vault = Vault.withStorage(storage);

  // Startup and SAF waits must not extend the host's absolute deadline.
  if (!DateTime.now().isBefore(deadline)) return;
  // Not a failure: the system would only try again. The app says it when opened.
  if ((await readVaultFormat(storage) ?? 0) > vaultFormat) return;
  if (!await VaultLock.acquire(storage, 'service', validUntil: deadline)) {
    debugPrint('vaultService: UI holds the vault lock, skipping');
    return;
  }
  var handover = false;
  Future<void>? handoverCheck;
  Future<void> checkHandover() async {
    handover |= await VaultLock.handoverRequested(storage);
  }

  // The scanner's cancellation hook is synchronous; keep its disk probe off
  // the per-note path while allowing the UI's 30 s handover window.
  final handoverTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
    if (handoverCheck != null) return;
    handoverCheck = checkHandover()
        .catchError((Object error) {
          debugPrint('vaultService handover check failed: $error');
        })
        .whenComplete(() => handoverCheck = null);
  });
  try {
    await checkHandover();
    if (handover) return;
    if (await backgroundSyncRecentlyCompleted(
      storage,
      within: switch (pace) {
        SyncPace.halfHour => const Duration(minutes: 25),
        SyncPace.day => const Duration(hours: 24),
        _ => const Duration(minutes: 5),
      },
    )) {
      return;
    }
    if (!DateTime.now().isBefore(deadline)) return;
    // No conflict gate. This path kept the blanket suspend that the foreground
    // dropped, so one pending record still stopped the whole vault syncing —
    // on the *unattended* path, which is the one that runs for hours and caused
    // the original 695-article stall. It was also self-perpetuating: the three
    // repairs that clear such a record (the donor-conflict discard,
    // _refreshConflictRemote and _markConflictRemoteDeleted) all live inside
    // sync(), i.e. behind this gate. The loop skips conflicted paths one by one
    // and pollIsUnchanged already refuses to shortcut while a conflict is
    // pending, so nothing else was relying on it.
    // Cheap Depth:0 etag probe first — most periodic runs find nothing new
    // and should cost one request, not a full crawl.
    if (await NextcloudSync(cloud).pollIsUnchanged(vault, dirty: false)) {
      return;
    }
    await checkHandover();
    if (handover) return;
    final result = await NextcloudSync(cloud).sync(
      vault,
      trigger: 'background',
      isCancelled: () =>
          handover || DateTime.now().isAfter(deadline) || when.pace != pace,
    );
    if (!result.requiresIndexRefresh) return;
    await checkHandover();
    if (handover) return;

    FlutterTypstInspector? inspector;
    Object? inspectorError;
    try {
      inspector = await FlutterTypstInspector.create();
    } catch (error) {
      // Native Typst stays optional; the scanner falls back to source parsing.
      // But this process runs unattended for hours, so swallowing the reason
      // meant the context with the least observability had none at all: a
      // background rebuild could degrade the whole vault to source parsing
      // with nothing anywhere recording why.
      inspectorError = error;
    }
    try {
      // The same routine the worker and the CLI run. Validation is the one
      // step this context drops, and deliberately: nothing here renders
      // PkmsProblems, so building the report would be work no one reads. The
      // trace below is this process's only channel.
      await checkHandover();
      if (handover) return;
      // Only reads the list: the system ends this process for its own reasons.
      await vault.trackPageReads(counts: false);
      MaintenanceIndexed? indexed;
      await for (final event in vault.maintenance.run(
        inspector: inspector,
        deviceId: registry.deviceId,
        validate: false,
        flushSearchOnFinish: true,
        // Stop cooperatively before the platform stops us mid-write. The
        // scanner already honours this hook; the service was the one caller
        // that passed nothing, so a cold rebuild was guaranteed to be killed
        // partway on a large vault.
        isCancelled: () => handover || DateTime.now().isAfter(deadline),
      )) {
        if (event is MaintenanceIndexed) indexed = event;
      }
      if (indexed case MaintenanceIndexed(
        :final index,
        :final donorReuse,
        :final donorPublishError,
        :final parsedNotes,
        :final durationMs,
      )) {
        await appendVaultTrace(vault, [
          {
            'timestamp': DateTime.now().toUtc().toIso8601String(),
            'event': 'indexed',
            'trigger': 'background',
            'notes': index.notes.length,
            'parsedNotes': parsedNotes,
            'durationMs': durationMs,
            'stageMillis': Map.of(vault.maintenance.stageMillis),
            'tasks': index.tasks.length,
            'reusedNotes': donorReuse.notes,
            'reusedDevices': donorReuse.devices,
            'skippedDonors': donorReuse.skipped,
            if (inspectorError != null)
              'errorMessage': 'Native Typst did not start: $inspectorError',
            if (donorPublishError != null)
              'donorPublishError': '$donorPublishError',
          },
        ]).catchError((_) {});
      }
    } finally {
      inspector?.dispose();
    }
  } on SyncNeedsReview {
    // No file moved. The app shows the list when it is opened.
  } on SyncCancelled {
    // Sync saved a partial checkpoint; the UI will resume it.
  } on IndexBuildCancelled {
    // Maintenance stopped at a safe checkpoint; the UI will scan after sync.
  } finally {
    handoverTimer.cancel();
    await handoverCheck;
    await VaultLock.release(storage, 'service');
  }
}

/// Into the app log, and kept for the error reports of the app's next start.
Future<void> recordBackgroundFailure(
  Directory support,
  Object error,
  StackTrace stack,
) async {
  await AppLog(
    File('${support.path}/app_log.jsonl'),
  ).record('background sync', error, stack);
  await ErrorReports.keepForNextStart(support, error, stack);
}

/// Check successful runs, not sync_state.json's mtime: failures checkpoint it too.
Future<bool> backgroundSyncRecentlyCompleted(
  VaultStorage storage, {
  DateTime? now,
  Duration within = const Duration(minutes: 5),
}) async {
  now ??= DateTime.now();
  try {
    final lines = (await (await deviceLocalStorage(
      storage,
    )).readText('.anthorum/sync_trace.jsonl')).split('\n');
    for (final line in lines.reversed) {
      if (line.isEmpty) continue;
      try {
        final event = jsonDecode(line) as Map<String, dynamic>;
        if (event['event'] != 'completed' &&
            event['event'] != 'no-change-shortcut') {
          continue;
        }
        final at = DateTime.tryParse(event['timestamp'] as String);
        if (at == null) continue;
        final age = now.difference(at);
        return !age.isNegative && age < within;
      } on FormatException {
        continue;
      } on TypeError {
        continue;
      }
    }
  } catch (_) {
    // Missing/unreadable diagnostics must not prevent synchronization.
  }
  return false;
}
