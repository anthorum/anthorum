import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'background_sync_notice.dart';
import '../nextcloud_sync.dart';
import '../sync_review.dart';
import '../nextcloud_sync/conflict_choice.dart';
import '../nextcloud_sync/vault_hint.dart';
import '../vault_registry.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../sync_status.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';

class SyncDashboardData {
  const SyncDashboardData({
    required this.storageName,
    required this.storageLocation,
    required this.cloud,
    required this.syncing,
    required this.vaultOpen,
    required this.desktopManaged,
    required this.storageHealthy,
    required this.conflicts,
    required this.events,
    this.backupPath,
    this.stage,
    this.error,
    this.result,
    this.lastSyncAt,
    this.pairedDevices = 0,
    this.cloudHint,
    this.cloudVia,
    this.liveOn,
    this.reviews = const [],
    this.waiting = 0,
  });

  /// Pages that wait for a paired device ([SyncStatusKind.waitsForDevice]).
  final int waiting;

  /// Big syncs that wait until the person has seen what they would do.
  final List<SyncReview> reviews;

  /// Devices paired with this vault for P2P sync.
  final int pairedDevices;

  /// Whether this device types together in notes open on two paired devices
  /// (docs/sharing.md, Typing together); null hides the switch.
  final bool? liveOn;

  /// The Nextcloud server another device set up for this vault, when this
  /// device has none ([nextcloudHintPath]).
  final NextcloudHint? cloudHint;

  /// The paired device that syncs this vault with [cloudHint]'s server, when
  /// it is one of this vault's paired devices.
  final String? cloudVia;
  final String storageName;
  final String storageLocation;
  final String? backupPath;
  final String? stage;
  final NextcloudConfig? cloud;
  final bool syncing;
  final bool vaultOpen;
  final bool desktopManaged;
  final bool storageHealthy;
  final String? error;
  final SyncResult? result;
  final DateTime? lastSyncAt;
  final List<SyncConflict> conflicts;
  final List<Map<String, Object?>> events;
}

// Surface: settingsSync
// Frame: sync_dashboard_page, sync_dashboard_paired_cloud
// Frame: sync_resolve_all_sheet
class SyncDashboardScreen extends StatefulWidget {
  const SyncDashboardScreen({
    super.key,
    required this.load,
    required this.onSync,
    required this.onConfigure,
    required this.onResolve,
    required this.onResolveAll,
    this.remoteNameOf,
    required this.onCopyDiagnostics,
    this.onDevices,
    this.onLive,
    this.onBigSync,
  });

  /// Shows what a big sync would do, for the person to choose.
  final Future<void> Function(SyncReview)? onBigSync;

  final Future<SyncDashboardData> Function() load;

  /// Opens the Devices page (P2P pairing); null hides the link.
  final Future<void> Function()? onDevices;

  /// Turns typing together on or off for this device; null hides the switch.
  final Future<void> Function(bool on)? onLive;
  final Future<void> Function() onSync;
  final Future<bool> Function() onConfigure;
  final Future<void> Function(SyncConflict) onResolve;

  /// Applies one choice across every listed conflict. The caller owns the
  /// confirmation and the batching; this screen only asks which side.
  final Future<void> Function(SyncConflictResolution) onResolveAll;

  /// What the other side of a conflict is called.
  final String Function(SyncConflict)? remoteNameOf;
  final Future<void> Function() onCopyDiagnostics;

  @override
  State<SyncDashboardScreen> createState() => _SyncDashboardScreenState();
}

class _SyncDashboardScreenState extends State<SyncDashboardScreen> {
  SyncDashboardData? data;
  Object? loadError;

  /// Reloads that failed in a row. One can fail between two good ones; a card
  /// for it would come and go within a second.
  int _failedReloads = 0;
  static const _failedReloadsShown = 3;
  bool running = false;

  /// The running action is the set-up window: nothing syncs yet.
  bool _settingUp = false;
  Future<void>? _reloading;
  Timer? _refresh;

  /// Conflicts whose resolve is in flight, keyed by id.
  ///
  /// Lives on the State, not on [SyncDashboardData]: `_reload` replaces that
  /// snapshot wholesale twice a second, so anything stored there is destroyed
  /// on the next tick — while the row itself stays until the record is gone
  /// from disk, which is exactly the span the user needs to see.
  final Set<String> _resolving = {};

  /// This screen holds a *snapshot*, not a live view of the controller, and
  /// `_run` refuses to act while that snapshot says a sync is in flight. So a
  /// snapshot that gets stuck on `syncing: true` disables every action on the
  /// screen — conflict resolution included — with no visible cause. Observed on
  /// a real device: the spinner claimed "Syncing…" for nine minutes after the
  /// sync service had stopped, and only force-quitting the app cleared it.
  ///
  /// Refreshing for the life of the screen rather than only during `_run` means
  /// a stale value survives one tick instead of forever.
  @override
  void initState() {
    super.initState();
    unawaited(_reload());
    _refresh = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => unawaited(_reload()),
    );
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  Future<void> _reload() async {
    // Single-flight. `load()` does several SAF round trips and routinely takes
    // longer than the refresh interval, so without this two loads overlap and
    // the slower one can land last — pinning `data` to the older snapshot.
    if (_reloading != null) return;
    final done = Completer<void>();
    _reloading = done.future;
    try {
      final loaded = await widget.load();
      if (mounted) {
        setState(() {
          data = loaded;
          loadError = null;
          _failedReloads = 0;
        });
      }
    } catch (error) {
      // Keep the error visible even when a previous snapshot exists: silently
      // holding on to stale data is how the screen froze without saying so.
      if (mounted) {
        setState(() {
          loadError = error;
          _failedReloads++;
        });
      }
    } finally {
      _reloading = null;
      done.complete();
    }
  }

  /// [_reload] after something changed: a load that runs already can hold what
  /// was there before.
  Future<void> _reloadNow() async {
    while (_reloading != null) {
      await _reloading;
    }
    await _reload();
  }

  /// Resolving a conflict is deliberately *not* routed through [_run].
  ///
  /// It contends with nothing the other actions contend with: one Depth:0
  /// probe and one file write. But `workspace.resolveConflict` awaits
  /// `refreshIndex(always: true)`, which awaits any scan already running plus
  /// one queued repeat — a full vault scan, hours on a large vault. Held behind
  /// `running`, that allowed exactly **one resolve per scan cycle**: the second
  /// tap and every tap after it hit the guard and died silently, with the row
  /// still showing its chevron.
  ///
  /// That was the whole reported symptom — "I can resolve one, then nothing
  /// happens until I force-quit the app."
  Future<void> _resolve(SyncConflict conflict) async {
    if (_resolving.contains(conflict.id)) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _resolving.add(conflict.id));
    try {
      await widget.onResolve(conflict);
      await _reloadNow();
    } catch (error, stack) {
      showError(messenger, 'open the two versions', error, stack: stack);
    } finally {
      if (mounted) {
        setState(() => _resolving.remove(conflict.id));
      } else {
        _resolving.remove(conflict.id);
      }
    }
  }

  /// A name from the sync's log, such as `push-local`, as words.
  static String _words(Object name) {
    final words = '$name'.replaceAll('-', ' ');
    return words.isEmpty
        ? words
        : '${words[0].toUpperCase()}${words.substring(1)}';
  }

  static String _seconds(Object? millis) => millis is num
      ? '${(millis / 1000).toStringAsFixed(millis < 9950 ? 1 : 0)} s'
      : '';

  /// The newest change on either side, else when the conflict was found.
  static DateTime _changedAt(SyncConflict conflict) {
    final local = conflict.localModified, remote = conflict.remoteModified;
    if (local == null || remote == null) {
      return local ?? remote ?? conflict.createdAt;
    }
    return local.isAfter(remote) ? local : remote;
  }

  /// What the other side is called; [cloud] not ready: it is a paired device.
  String _remoteName(NextcloudConfig? cloud) => !(cloud?.isReady ?? false)
      ? 'the other device'
      : cloud!.isWebDav
      ? 'the server'
      : 'Nextcloud';

  /// What the other side of [conflict] is called: a paired device by its name.
  String _otherSide(SyncConflict conflict) =>
      widget.remoteNameOf?.call(conflict) ?? _remoteName(data?.cloud);

  String _otherSideOfAll(List<SyncConflict> conflicts) {
    final names = {for (final conflict in conflicts) _otherSide(conflict)};
    return names.length == 1 ? names.single : 'the other side';
  }

  /// Asks which side wins, then hands the whole batch to the caller.
  ///
  /// Deliberately not a default: applying "keep this device" across a backlog
  /// can discard whatever the other side added, and that is precisely the
  /// mistake the single-conflict dialog was changed to stop making.
  Future<void> _resolveAll(
    List<SyncConflict> conflicts, {
    required String remote,
  }) async {
    final count = conflicts.length;
    const listed = 5;
    var review = false;
    // Frame: sync_resolve_all_sheet
    final choice = await showAppSheet<SyncConflictResolution>(
      context,
      isScrollControlled: true,
      builder: (sheet) => AppSheet(
        title: 'Resolve $count conflicts',
        children: [
          for (final conflict in conflicts.take(listed))
            Text(
              '${conflictPageName(conflict.path)} · '
              '${shortStamp(_changedAt(conflict).toIso8601String())}',
            ),
          if (count > listed) Text('and ${count - listed} more'),
          const SizedBox(height: kSpace8),
          // Surface: settingsSync
          ListTile(
            leading: const Icon(AppIcons.checkNext),
            title: const Text('Review one by one'),
            subtitle: const Text('Nothing is lost: you see both versions'),
            onTap: () {
              review = true;
              Navigator.pop(sheet);
            },
          ),
          // Surface: settingsSync
          ListTile(
            leading: const Icon(Icons.smartphone),
            title: const Text("Keep this device's version"),
            subtitle: Text('What was changed on $remote is lost'),
            onTap: () => Navigator.pop(sheet, SyncConflictResolution.keepLocal),
          ),
          // Surface: settingsSync
          ListTile(
            leading: const Icon(AppIcons.cloud),
            title: Text("Keep $remote's version"),
            subtitle: const Text('What was changed on this device is lost'),
            onTap: () =>
                Navigator.pop(sheet, SyncConflictResolution.keepRemote),
          ),
        ],
      ),
    );
    if (review) {
      for (final conflict in conflicts) {
        bool waits() =>
            data?.conflicts.any((left) => left.id == conflict.id) ?? true;
        if (!mounted) return;
        // Settled together with the one before.
        if (!waits()) continue;
        await _resolve(conflict);
        // Closed without a choice: the person has had enough for now.
        if (waits()) return;
      }
      return;
    }
    if (choice == null || !mounted) return;
    // Every row it covers, for the same reason a single resolve marks its own:
    // a batch is N network writes, and without this the whole list sits
    // unchanged exactly as it did before Block A. It also stops the button
    // launching a second batch over the first, and stops a row being resolved
    // individually while the batch already owns it.
    final ids = conflicts.map((conflict) => conflict.id).toList();
    setState(() => _resolving.addAll(ids));
    try {
      await widget.onResolveAll(choice);
      await _reloadNow();
    } finally {
      if (mounted) {
        setState(() => _resolving.removeAll(ids));
      } else {
        _resolving.removeAll(ids);
      }
    }
  }

  Future<void> _run(
    Future<void> Function() action, {
    bool setUp = false,
  }) async {
    // Never refuse silently. The same regression has now been fixed twice in
    // this codebase (`_setTaskStatus`, `_setNoteProperty`); a bare `return`
    // here made it three.
    if (running) {
      showSnack(context, 'Still finishing the last action…');
      return;
    }
    if (data?.syncing == true) {
      showSnack(context, 'Sync is running — try again in a moment');
      return;
    }
    setState(() {
      running = true;
      _settingUp = setUp;
    });
    try {
      await action();
    } finally {
      await _reloadNow();
      if (mounted) setState(() => running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = data;
    final busy = running || (value?.syncing ?? false);
    return Scaffold(
      appBar: AppBar(centerTitle: false, title: const Text('Sync')),
      body: value == null
          ? loadError == null
                ? const Center(child: LoadingIndicator())
                : AppEmptyState.error(
                    title: 'Could not load sync status',
                    hint:
                        'Anthorum could not read the sync state of this vault. '
                        'Check the connection and the vault folder, then '
                        'retry.',
                    details: '$loadError',
                    primaryAction: FilledButton(
                      onPressed: _reload,
                      child: const Text('Retry'),
                    ),
                  )
          : RefreshIndicator(
              onRefresh: _reload,
              child: ListView(
                padding: const EdgeInsets.all(kSpace16),
                children: [
                  if (value.cloud != null) const BackgroundSyncNotice(),
                  if (_failedReloads >= _failedReloadsShown) ...[
                    Card(
                      key: const Key('sync-stale-card'),
                      color: Theme.of(context).colorScheme.errorContainer,
                      child: const ListTile(
                        leading: Icon(Icons.error_outline),
                        title: Text('This page is not up to date'),
                        subtitle: Text(
                          'Anthorum cannot read the sync state of this vault '
                          'now. It tries again by itself.',
                        ),
                      ),
                    ),
                    const SizedBox(height: kSpace12),
                  ],
                  // Its own element, above everything. The error used to reach
                  // the screen only through the status card's subtitle, one
                  // contested line that "Syncing…" and "N conflicts need
                  // review" both outrank — so the failure that mattered most
                  // was the one thing that could not be read.
                  if (value.error != null) ...[
                    Card(
                      key: const Key('sync-error-card'),
                      color: Theme.of(context).colorScheme.errorContainer,
                      child: ListTile(
                        leading: const Icon(Icons.error_outline),
                        title: const Text('Last action failed'),
                        subtitle: Text(value.error!),
                      ),
                    ),
                    const SizedBox(height: kSpace12),
                  ],
                  if (value.result?.skippedPaths.isNotEmpty ?? false) ...[
                    Card(
                      key: const Key('sync-skipped-card'),
                      color: Theme.of(context).colorScheme.errorContainer,
                      child: ListTile(
                        leading: const Icon(AppIcons.warning),
                        title: Text(
                          value.result!.skippedPaths.length == 1
                              ? '1 file was skipped'
                              : '${value.result!.skippedPaths.length} files were skipped',
                        ),
                        subtitle: Text(
                          '${value.result!.skippedPaths.length == 1 ? 'Its name does' : 'Their names do'} not work on Windows:\n${value.result!.skippedPaths.join('\n')}',
                        ),
                      ),
                    ),
                    const SizedBox(height: kSpace12),
                  ],
                  _SyncStatusCard(
                    syncing: running && !_settingUp || value.syncing,
                    stage: value.stage,
                    vaultOpen: value.vaultOpen,
                    storageHealthy: value.storageHealthy,
                    cloudConfigured: value.cloud?.isReady ?? false,
                    desktopManaged: value.desktopManaged,
                    result: value.result,
                    lastSyncAt: value.lastSyncAt,
                    error: value.error,
                    conflicts: value.conflicts.length,
                    reviews: value.reviews.length,
                    waiting: value.waiting,
                    onBigSync: value.reviews.isEmpty || widget.onBigSync == null
                        ? null
                        : () => unawaited(
                            _run(() => widget.onBigSync!(value.reviews.first)),
                          ),
                    pairedDevices: value.pairedDevices,
                    cloudElsewhere: value.cloud?.isReady ?? false
                        ? null
                        : value.cloudVia ?? value.cloudHint?.deviceName,
                    onDevices: widget.onDevices == null
                        ? null
                        : () => unawaited(widget.onDevices!()),
                    onSync:
                        running ||
                            value.syncing ||
                            !value.vaultOpen ||
                            !value.storageHealthy ||
                            value.conflicts.isNotEmpty
                        ? null
                        : () => unawaited(_run(widget.onSync)),
                    onReview: value.conflicts.isEmpty
                        ? () {}
                        : () => unawaited(_resolve(value.conflicts.first)),
                  ),
                  const SizedBox(height: kSpace16),
                  if (widget.onDevices != null) ...[
                    Card(
                      key: const Key('sync-devices-card'),
                      // Surface: settingsSync
                      child: ListTile(
                        leading: const Icon(Icons.devices_outlined),
                        title: const Text('Paired devices'),
                        subtitle: Text(switch (value.pairedDevices) {
                          0 => 'Sync directly with another device of yours',
                          1 => '1 device syncs this vault directly',
                          final n => '$n devices sync this vault directly',
                        }),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => unawaited(widget.onDevices!()),
                      ),
                    ),
                    const SizedBox(height: kSpace12),
                    if (value.pairedDevices > 0 &&
                        value.liveOn != null &&
                        widget.onLive != null) ...[
                      Card(
                        key: const Key('sync-live-card'),
                        // Surface: typingTogether
                        child: SwitchListTile(
                          secondary: const Icon(Icons.keyboard_outlined),
                          title: const Text('Typing together'),
                          subtitle: const Text(
                            'This device · see typing as it happens',
                          ),
                          value: value.liveOn!,
                          onChanged: busy
                              ? null
                              : (on) => unawaited(
                                  guarded(
                                    context,
                                    'save this choice',
                                    () => _run(() => widget.onLive!(on)),
                                  ),
                                ),
                        ),
                      ),
                      const SizedBox(height: kSpace12),
                    ],
                  ],
                  Card(
                    child: ListTile(
                      leading: const Icon(AppIcons.folderOpen),
                      title: Text(value.storageName),
                      subtitle: Text(
                        [
                          readableVaultLocation(value.storageLocation),
                          value.storageHealthy
                              ? 'Anthorum can read and save files here.'
                              : 'Anthorum cannot save files here.',
                          if (value.backupPath != null)
                            'Recovery backup: ${value.backupPath}',
                        ].join('\n'),
                      ),
                      isThreeLine: true,
                    ),
                  ),
                  Card(
                    // Surface: settingsSync
                    child: ListTile(
                      leading: const Icon(AppIcons.cloud),
                      title: Text(
                        value.cloud?.isReady ?? false
                            ? value.cloud!.serverUrl
                            : value.cloudHint != null
                            ? 'Nextcloud on ${value.cloudHint!.host}'
                            : 'Set up Nextcloud',
                      ),
                      subtitle: value.cloud?.isReady ?? false
                          ? Text(
                              '${value.cloud!.username} · ${value.cloud!.remoteFolder}',
                            )
                          : value.cloudHint != null
                          ? Text(
                              cloudHintSubtitle(
                                value.cloudHint!,
                                via: value.cloudVia,
                              ),
                            )
                          : const Text(
                              'Local folder remains available offline.',
                            ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: busy
                          ? null
                          : () => _run(() async {
                              await widget.onConfigure();
                            }, setUp: true),
                    ),
                  ),
                  if (value.conflicts.isNotEmpty) ...[
                    const SizedBox(height: kSpace16),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Conflicts',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                        // Only worth offering for a backlog. One conflict is
                        // a decision, not a chore.
                        if (value.conflicts.length > 1)
                          TextButton(
                            onPressed: _resolving.isEmpty
                                ? () => unawaited(
                                    _resolveAll(
                                      value.conflicts,
                                      remote: _otherSideOfAll(value.conflicts),
                                    ),
                                  )
                                : null,
                            child: Text(
                              'Resolve all ${value.conflicts.length}',
                            ),
                          ),
                      ],
                    ),
                    for (final conflict in value.conflicts)
                      Card(
                        // Keyed by id, not by position. The rows rebuild twice
                        // a second from a fresh snapshot; unkeyed, a list that
                        // reorders or shrinks between two reloads moves a
                        // different record under the finger mid-tap.
                        key: ValueKey('conflict-${conflict.id}'),
                        color: Theme.of(context).colorScheme.errorContainer,
                        child: ListTile(
                          leading: const Icon(AppIcons.warning),
                          title: Text(conflict.path),
                          subtitle: Text(
                            _resolving.contains(conflict.id)
                                ? 'Resolving… uploading and cleaning up'
                                : conflict.localExists && conflict.remoteExists
                                ? 'Both copies changed'
                                : conflict.localExists
                                ? 'Deleted on ${_otherSide(conflict)}; changed on this device'
                                : 'Deleted on this device; changed on ${_otherSide(conflict)}',
                          ),
                          trailing: _resolving.contains(conflict.id)
                              ? const LoadingIndicator(
                                  size: kIcon,
                                  strokeWidth: 2,
                                )
                              : const Icon(Icons.chevron_right),
                          onTap: _resolving.contains(conflict.id)
                              ? null
                              : () => unawaited(_resolve(conflict)),
                        ),
                      ),
                  ],
                  if (value.result != null) ...[
                    const SizedBox(height: kSpace16),
                    _SyncDistribution(result: value.result!),
                  ],
                  const SizedBox(height: kSpace24),
                  // For a fault report, not for the person: closed, and in
                  // the sync's own words inside.
                  ExpansionTile(
                    key: const Key('sync-technical-details'),
                    tilePadding: EdgeInsets.zero,
                    title: const Text('Technical details'),
                    subtitle: Text(
                      value.events.isEmpty
                          ? 'No sync events recorded'
                          : 'What each sync did, to find a fault',
                    ),
                    children: [
                      for (final event in value.events)
                        ExpansionTile(
                          title: Text(
                            [
                              _words(event['event'] ?? 'event'),
                              if (event['trigger'] != null)
                                _words(event['trigger']!),
                            ].join(' · '),
                          ),
                          subtitle: Text(
                            shortStamp(event['timestamp']?.toString() ?? ''),
                          ),
                          children: [
                            if (event['stage'] != null)
                              ListTile(
                                title: Text(
                                  'Stopped at: ${_words(event['stage']!)}',
                                ),
                                subtitle: event['path'] == null
                                    ? null
                                    : Text(event['path'].toString()),
                              ),
                            if (event['errorMessage'] != null)
                              ListTile(
                                leading: const Icon(Icons.error_outline),
                                title: Text(event['errorMessage'].toString()),
                              ),
                            // Recorded on every pass since the timings landed, and
                            // rendered nowhere — the numbers that decided what to
                            // optimise had to be read out of the clipboard.
                            if (event['stageMillis'] is Map)
                              for (final stage
                                  in (event['stageMillis']! as Map).entries)
                                ListTile(
                                  dense: true,
                                  title: Text(_words(stage.key as Object)),
                                  trailing: Text(_seconds(stage.value)),
                                ),
                            if (event['reusedNotes'] != null)
                              ListTile(
                                dense: true,
                                title: Text(
                                  'Pages taken from other devices: '
                                  '${event['reusedNotes']}',
                                ),
                                subtitle: Text(
                                  'Pages read: ${event['notes']} · '
                                  'Devices: ${event['reusedDevices']}, '
                                  'left out: ${event['skippedDonors']}',
                                ),
                              ),
                            for (final decision
                                in event['decisions'] is List
                                    ? event['decisions']! as List
                                    : const [])
                              ListTile(
                                dense: true,
                                title: Text(
                                  (decision as Map)['path'].toString(),
                                ),
                                subtitle: Text(
                                  '${_words(decision['action'] as Object)} · '
                                  '${_words(decision['reason'] as Object)}',
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                  const SizedBox(height: kSpace12),
                  OutlinedButton.icon(
                    onPressed: widget.onCopyDiagnostics,
                    icon: const Icon(Icons.copy_all_outlined),
                    label: const Text('Share diagnostics'),
                  ),
                  // Say where the logs go before the share menu opens
                  // (desktop persona round 2026-12-17).
                  Padding(
                    padding: const EdgeInsets.only(top: kSpace4),
                    child: Text(
                      'Opens your share menu with one text file: the sync '
                      'trace and app errors on this device. Nothing is sent '
                      'until you pick where it goes.',
                      key: const Key('diagnostics-hint'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class SyncIconButton extends StatefulWidget {
  const SyncIconButton({
    super.key,
    required this.syncing,
    required this.vaultOpen,
    required this.storageHealthy,
    required this.configured,
    required this.desktopManaged,
    required this.error,
    required this.conflicts,
    required this.result,
    required this.onPressed,
    this.pairedDevices = 0,
    this.reviews = 0,
    this.waiting = 0,
    this.showLabel = false,
    this.saved,
    this.waitingForServer = false,
  });

  /// The sync has not had the server's first answer yet. Only then can 30
  /// seconds without one mean that it does not answer: a long upload is not that.
  final bool waitingForServer;

  final int pairedDevices;

  /// Big syncs that wait for the person.
  final int reviews;
  final int waiting;

  /// Wide windows: the state as words beside the icon, not only a tooltip.
  final bool showLabel;

  /// The open note's save state for the label ("Saved" / "Saving…");
  /// null when no note is open.
  final bool? saved;

  final bool syncing;
  final bool vaultOpen;
  final bool storageHealthy;
  final bool configured;
  final bool desktopManaged;
  final String? error;
  final int conflicts;
  final SyncResult? result;
  final VoidCallback onPressed;

  @override
  State<SyncIconButton> createState() => _SyncIconButtonState();
}

class _SyncIconButtonState extends State<SyncIconButton> {
  Timer? _timeout;
  bool _unreachable = false;

  @override
  void initState() {
    super.initState();
    _watchSync();
  }

  @override
  void didUpdateWidget(covariant SyncIconButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.syncing != widget.syncing ||
        oldWidget.waitingForServer != widget.waitingForServer) {
      _watchSync();
    }
  }

  void _watchSync() {
    _timeout?.cancel();
    _unreachable = false;
    if (widget.syncing && widget.waitingForServer) {
      _timeout = Timer(const Duration(seconds: 30), () {
        if (mounted) setState(() => _unreachable = true);
      });
    }
  }

  @override
  void dispose() {
    _timeout?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final kind = syncStatusKind(
      vaultOpen: w.vaultOpen,
      storageHealthy: w.storageHealthy,
      cloudConfigured: w.configured,
      desktopManaged: w.desktopManaged,
      syncing: w.syncing,
      error: w.error,
      conflicts: w.conflicts,
      result: w.result,
      pairedDevices: w.pairedDevices,
      reviews: w.reviews,
      waiting: w.waiting,
    );
    // The name says the state and what a tap does, so a screen reader or a
    // long press tells more than the icon (persona roles 2026-12-16).
    final label = _unreachable
        ? 'Still trying to connect…'
        : syncStatusTitle(kind, conflicts: w.conflicts, waiting: w.waiting);
    // Nothing is shared or synced: no mark. A tick in a circle was taken for
    // the tasks by every newcomer (NU.14). A wide window still says Saved.
    if (kind == SyncStatusKind.notConfigured) {
      final saved = w.saved;
      if (!w.showLabel || saved == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: kSpace8),
        child: Center(
          widthFactor: 1,
          child: Text(
            saved ? 'Saved' : 'Saving…',
            key: const Key('sync-status-label'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
    }
    final icon = switch (kind) {
      SyncStatusKind.vaultClosed => AppIcons.folder,
      SyncStatusKind.storageUnavailable => AppIcons.storageUnavailable,
      SyncStatusKind.desktopManaged => AppIcons.syncManaged,
      // Returned above.
      SyncStatusKind.notConfigured => AppIcons.syncOff,
      SyncStatusKind.devicesOnly => Icons.devices_outlined,
      SyncStatusKind.syncing => AppIcons.syncBusy,
      SyncStatusKind.paused => AppIcons.syncPaused,
      SyncStatusKind.review || SyncStatusKind.conflicts => AppIcons.warning,
      SyncStatusKind.waitsForDevice => AppIcons.queued,
      SyncStatusKind.ready => AppIcons.syncReady,
      SyncStatusKind.upToDate || SyncStatusKind.synced => AppIcons.syncOk,
    };
    final iconWidget = w.syncing && !_unreachable
        ? const LoadingIndicator(size: kIconSmall, strokeWidth: 2)
        : Icon(_unreachable ? AppIcons.warning : icon);
    if (w.showLabel) {
      final where = _unreachable
          ? 'Still trying to connect…'
          : syncStatusBadge(kind, conflicts: w.conflicts, waiting: w.waiting);
      final text = switch (w.saved) {
        null => where,
        true => 'Saved · $where',
        false => 'Saving… · $where',
      };
      return Tooltip(
        message: label,
        child: TextButton.icon(
          key: const Key('sync-status-label'),
          onPressed: w.onPressed,
          icon: iconWidget,
          label: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: kSyncLabelMaxWidth),
            child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
      );
    }
    return IconButton(onPressed: w.onPressed, tooltip: label, icon: iconWidget);
  }
}

class _SyncDistribution extends StatelessWidget {
  const _SyncDistribution({required this.result});

  final SyncResult result;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final values = [
      ('Uploaded', result.uploaded, colors.primary),
      ('Downloaded', result.downloaded, colors.tertiary),
      ('Deleted here', result.deletedLocal, colors.secondary),
      ('Deleted remote', result.deletedRemote, colors.secondary),
      ('Renamed', result.renamed, colors.secondary),
      ('Unchanged', result.skipped, colors.outlineVariant),
      ('Repaired', result.repaired, colors.secondary),
      ('Conflicts', result.conflicts, colors.error),
    ];
    final visible = values.where((item) => item.$2 > 0).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Latest sync', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 10),
        if (visible.isEmpty)
          const Text('No files needed changes.')
        else
          ClipRRect(
            borderRadius: BorderRadius.circular(kRadiusSmall),
            child: SizedBox(
              height: 12,
              child: Row(
                children: [
                  for (final item in visible)
                    Expanded(
                      flex: item.$2,
                      child: ColoredBox(color: item.$3),
                    ),
                ],
              ),
            ),
          ),
        const SizedBox(height: kSpace12),
        Wrap(
          spacing: kSpace16,
          runSpacing: 10,
          children: [
            for (final item in visible)
              _SyncMetric(label: item.$1, value: item.$2, color: item.$3),
          ],
        ),
        const SizedBox(height: kSpace12),
        Text(
          '${result.remoteCount} files on the server',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _SyncMetric extends StatelessWidget {
  const _SyncMetric({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final int value;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 6),
      Text('$label $value'),
    ],
  );
}

class _SyncStatusCard extends StatelessWidget {
  const _SyncStatusCard({
    required this.syncing,
    required this.vaultOpen,
    required this.storageHealthy,
    required this.cloudConfigured,
    required this.desktopManaged,
    required this.result,
    required this.lastSyncAt,
    required this.error,
    required this.conflicts,
    required this.onSync,
    required this.onReview,
    this.pairedDevices = 0,
    this.reviews = 0,
    this.waiting = 0,
    this.onBigSync,
    this.onDevices,
    this.cloudElsewhere,
    this.stage,
  });

  /// What a running sync is doing.
  final String? stage;

  final int pairedDevices;
  final int reviews;
  final int waiting;
  final VoidCallback? onBigSync;

  /// The device that has Nextcloud for this vault when this one does not.
  final String? cloudElsewhere;
  final VoidCallback? onDevices;

  final bool syncing;
  final bool vaultOpen;
  final bool storageHealthy;
  final bool cloudConfigured;
  final bool desktopManaged;
  final SyncResult? result;
  final DateTime? lastSyncAt;
  final String? error;
  final int conflicts;
  final VoidCallback? onSync;
  final VoidCallback onReview;

  /// While a sync runs the card keeps the height it has without one, so what
  /// stands below doesn't move under the finger.
  @override
  Widget build(BuildContext context) => syncing
      ? Stack(
          children: [
            Visibility(
              visible: false,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: _card(context, syncing: false),
            ),
            Positioned.fill(child: _card(context, syncing: true)),
          ],
        )
      : _card(context, syncing: false);

  Widget _card(BuildContext context, {required bool syncing}) {
    final colors = Theme.of(context).colorScheme;
    final kind = syncStatusKind(
      vaultOpen: vaultOpen,
      storageHealthy: storageHealthy,
      cloudConfigured: cloudConfigured,
      desktopManaged: desktopManaged,
      syncing: syncing,
      error: error,
      conflicts: conflicts,
      result: result,
      pairedDevices: pairedDevices,
      reviews: reviews,
      waiting: waiting,
    );
    final icon = switch (kind) {
      SyncStatusKind.vaultClosed => AppIcons.folder,
      SyncStatusKind.storageUnavailable => AppIcons.storageUnavailable,
      SyncStatusKind.desktopManaged => AppIcons.syncManaged,
      SyncStatusKind.notConfigured => AppIcons.syncOff,
      SyncStatusKind.devicesOnly => Icons.devices_outlined,
      SyncStatusKind.syncing => AppIcons.syncBusy,
      SyncStatusKind.paused => AppIcons.syncPaused,
      SyncStatusKind.review || SyncStatusKind.conflicts => AppIcons.warning,
      SyncStatusKind.waitsForDevice => AppIcons.queued,
      SyncStatusKind.ready => AppIcons.syncReady,
      SyncStatusKind.upToDate || SyncStatusKind.synced => AppIcons.syncOk,
    };
    final title = syncStatusTitle(kind, conflicts: conflicts, waiting: waiting);
    final subtitle = switch (kind) {
      SyncStatusKind.vaultClosed =>
        error ?? 'Choose a vault folder before syncing.',
      SyncStatusKind.storageUnavailable =>
        error ?? 'Reselect the vault folder before syncing.',
      SyncStatusKind.desktopManaged => 'This folder syncs through the system.',
      SyncStatusKind.notConfigured => 'Connect Nextcloud to sync this vault.',
      SyncStatusKind.devicesOnly =>
        'Edits travel directly between your paired devices. '
            '${cloudElsewhere == null ? 'Nextcloud is not connected.' : 'Nextcloud is set up on $cloudElsewhere, not here.'}',
      SyncStatusKind.syncing => 'Checking this device and the server.',
      // Not the error text: it has its own card above, and printing it twice
      // just makes the screen noisier without making it clearer.
      SyncStatusKind.paused => 'The last action did not complete.',
      SyncStatusKind.review =>
        'Many files would change. Nothing moves until you choose.',
      SyncStatusKind.conflicts =>
        'Everything else keeps syncing. Your files are safe.',
      SyncStatusKind.waitsForDevice =>
        'Another text is on the server. After a day without the device, or '
            'when you type there, you choose.',
      SyncStatusKind.ready => 'No sync has completed in this session.',
      SyncStatusKind.upToDate => _lastChecked,
      SyncStatusKind.synced =>
        '${result!.uploaded} uploaded · ${result!.downloaded} downloaded · ${_lastChecked.toLowerCase()}',
    };
    final color = switch (kind) {
      SyncStatusKind.vaultClosed ||
      SyncStatusKind.storageUnavailable => colors.errorContainer,
      SyncStatusKind.desktopManaged ||
      SyncStatusKind.notConfigured => colors.surfaceContainerHighest,
      SyncStatusKind.devicesOnly => colors.primaryContainer,
      SyncStatusKind.syncing => colors.secondaryContainer,
      SyncStatusKind.paused => colors.errorContainer,
      SyncStatusKind.review ||
      SyncStatusKind.conflicts ||
      SyncStatusKind.waitsForDevice => colors.tertiaryContainer,
      SyncStatusKind.ready ||
      SyncStatusKind.upToDate ||
      SyncStatusKind.synced => colors.primaryContainer,
    };
    // A sync waits for the conflicts, so "Retry" could only be grey: offer what
    // there is to do.
    final choose = kind == SyncStatusKind.paused && conflicts > 0;
    final action = syncStatusAction(choose ? SyncStatusKind.conflicts : kind);
    final onAction = switch (kind) {
      SyncStatusKind.devicesOnly || SyncStatusKind.waitsForDevice => onDevices,
      SyncStatusKind.paused => choose ? onReview : onSync,
      SyncStatusKind.review => onBigSync,
      SyncStatusKind.conflicts => onReview,
      SyncStatusKind.ready ||
      SyncStatusKind.upToDate ||
      SyncStatusKind.synced => onSync,
      _ => null,
    };

    return Semantics(
      liveRegion: true,
      label: '$title. $subtitle',
      child: Card(
        color: color,
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            kSpace12,
            kSpace12,
            kSpace8,
            kSpace4,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  syncing
                      ? const LoadingIndicator(size: kIconSmall, strokeWidth: 2)
                      : Icon(icon, size: kIconSmall),
                  const SizedBox(width: kSpace12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        // The stage changes twice a second: seen, not read out.
                        if (syncing && stage != null)
                          ExcludeSemantics(
                            child: Text(
                              stage!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          )
                        else
                          Text(
                            subtitle,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (action != null)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(onPressed: onAction, child: Text(action)),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String get _lastChecked =>
      lastSyncAt == null ? 'Ready to sync' : 'Checked ${syncAgo(lastSyncAt!)}';
}

/// The Nextcloud card's line when only another device has the server.
String cloudHintSubtitle(NextcloudHint hint, {String? via}) => via != null
    ? 'Edits reach it through $via. Sign in to sync here directly.'
    : 'Set up on ${hint.deviceName ?? 'another device'}. '
          'Sign in to sync here directly.';
