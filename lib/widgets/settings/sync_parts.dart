// Surface: settingsSync
/// What the sync pages share: the actions, the cards, the sheets and the words
/// for the state of a device or a vault.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/date_format.dart';
import '../../p2p/bluetooth_sync.dart';
import '../../p2p/peer_entry.dart';
import '../../p2p/sync_attention.dart';
import '../../p2p/sync_overview.dart';
import '../../p2p/sync_record.dart';
import '../../sync_notices.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'sync_waiting_page.dart';

/// Tags offered on every device even before one is used.
const suggestedDeviceTags = ['family'];

/// What the dashboard and its pages can do. Null hides the action.
class SyncActions {
  SyncActions({
    required this.setTags,
    this.addDevice,
    this.syncNow,
    this.giveVault,
    this.answerOffer,
    this.remove,
    this.rename,
    this.pauseDevice,
    this.pauseVault,
    this.probe,
    this.openSync,
    this.openActivity,
    this.waiting,
    this.syncVault,
    this.openVersions,
    this.openFolder,
    this.vaultSize,
    this.skippedNames,
    BluetoothSync? bluetooth,
  }) : bluetooth = bluetooth ?? BluetoothSync.instance;

  final Future<void> Function(String nodeId, List<String> tags) setTags;

  /// Pairs a new device with the open vault.
  final Future<void> Function()? addDevice;

  /// Syncs every vault shared with one device now; false on failure.
  final Future<String?> Function(String nodeId)? syncNow;

  /// Offers a vault to devices (SO.2); returns how many took the offer in.
  final Future<int> Function(String vaultId, List<String> nodeIds)? giveVault;

  /// Accepts (true) or declines a vault another device offered this one; false
  /// when the offer no longer works.
  final Future<bool> Function(PendingVaultOffer offer, bool accept)?
  answerOffer;

  /// Unpairs a device from every vault it syncs.
  final Future<void> Function(String nodeId)? remove;
  final Future<void> Function(String nodeId, String name)? rename;
  final Future<void> Function(String nodeId, bool paused)? pauseDevice;
  final Future<void> Function(String vaultId, bool paused)? pauseVault;

  /// How a device is reachable now: lan, direct, relay or offline.
  final Future<String> Function(String nodeId)? probe;

  /// The open vault's Sync page: conflicts, folder access, skipped names.
  final Future<void> Function()? openSync;

  /// The history of synced files, all of it or one device's or vault's.
  final Future<void> Function({String? nodeId, String? vaultId})? openActivity;

  /// The files that wait for a device, in every vault this device has loaded.
  final List<SyncWaitingFile> Function()? waiting;

  /// Syncs one vault with its devices now; false on failure.
  final Future<String?> Function(String vaultId)? syncVault;

  /// The copies sync kept of a vault's files.
  final Future<void> Function(String vaultId)? openVersions;

  /// Desktop only: the vault's folder in the file manager.
  final Future<void> Function(String vaultId)? openFolder;

  /// Files and size from the saved sync record; null when unknown.
  final Future<SyncRecordSize?> Function(String vaultId)? vaultSize;

  /// The files of a vault skipped here for their names.
  final List<String> Function(String vaultId)? skippedNames;

  /// Sync over Bluetooth with paired phones nearby.
  final BluetoothSync bluetooth;
}

/// How a status line reads: fine, working or failed.
enum SyncTone { quiet, good, busy, error }

Color? toneColor(SyncTone tone, ColorScheme scheme) => switch (tone) {
  SyncTone.good => scheme.primary,
  SyncTone.busy => scheme.tertiary,
  SyncTone.error => scheme.error,
  SyncTone.quiet => scheme.onSurfaceVariant,
};

/// One vault or device on the dashboard: name, state, and what it links to.
class SyncCard extends StatelessWidget {
  const SyncCard({
    super.key,
    required this.icon,
    required this.title,
    this.status,
    this.tone = SyncTone.quiet,
    this.data,
    this.dataTone = SyncTone.quiet,
    this.detail,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String? status;
  final SyncTone tone;

  /// A second state line, under [status].
  final String? data;
  final SyncTone dataTone;
  final String? detail;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(kSpace12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: kSpace12,
            children: [
              Icon(icon, color: scheme.onSurfaceVariant),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (status != null)
                      Text(
                        status!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: toneColor(tone, scheme),
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    if (data != null)
                      Text(
                        data!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: toneColor(dataTone, scheme),
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    if (detail != null)
                      Text(
                        detail!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

IconData attentionIcon(SyncAttentionKind kind) => switch (kind) {
  SyncAttentionKind.bigSync => AppIcons.warning,
  SyncAttentionKind.conflicts => Icons.call_split,
  SyncAttentionKind.failed => AppIcons.syncPaused,
  SyncAttentionKind.offer => Icons.move_to_inbox_outlined,
  SyncAttentionKind.storage => AppIcons.storageUnavailable,
  SyncAttentionKind.skippedNames => Icons.drive_file_rename_outline,
  SyncAttentionKind.neverSynced ||
  SyncAttentionKind.longUnseen => AppIcons.syncOff,
  SyncAttentionKind.twin => AppIcons.syncManaged,
};

/// The top card's one state.
typedef SyncHeadline = ({IconData icon, String title, SyncTone tone});

/// What the top card says: the first of these that is true. "Synced" needs a
/// yes from every device; its time is the oldest among the vaults that have
/// devices.
SyncHeadline syncHeadline(
  SyncOverview data,
  SyncActivityState? activity, {
  required int needsYou,
}) {
  SyncHeadline quiet(String title, [IconData icon = AppIcons.syncReady]) =>
      (icon: icon, title: title, tone: SyncTone.quiet);
  if (activity?.running.isNotEmpty ?? false) {
    return (icon: AppIcons.syncBusy, title: 'Syncing', tone: SyncTone.busy);
  }
  if (needsYou > 0 || (activity?.failed.isNotEmpty ?? false)) {
    return (
      icon: AppIcons.syncPaused,
      title: switch (needsYou) {
        0 => 'Sync failed',
        1 => '1 thing needs you',
        _ => '$needsYou things need you',
      },
      tone: SyncTone.error,
    );
  }
  final waiting = data.filesWaiting();
  if (waiting > 0) {
    return quiet(changesWaiting(waiting));
  }
  final shared = [
    for (final vault in data.vaults)
      if (vault.deviceIds.isNotEmpty) vault,
  ];
  if (shared.isEmpty) {
    return data.vaults.any((vault) => vault.cloud)
        ? quiet('Syncs with Nextcloud')
        : quiet('Only on this device', AppIcons.syncOff);
  }
  final resting = {
    for (final device in data.devices)
      if (device.paused) device.nodeId,
  };
  final latest = [
    for (final vault in shared)
      if (!vault.paused && !vault.deviceIds.every(resting.contains))
        data.lastSyncOf(vault.id),
  ];
  if (latest.isEmpty) return quiet('Paused', AppIcons.syncPaused);
  final silent = data.unconfirmed();
  if (silent.isNotEmpty) return quiet(notConfirmedBy(silent));
  if (latest.contains(null)) return quiet('Not synced yet');
  final oldest = latest.nonNulls.reduce((a, b) => b.isBefore(a) ? b : a);
  return (
    icon: AppIcons.syncOk,
    title: 'Synced ${syncAgo(oldest)}',
    tone: SyncTone.good,
  );
}

/// A device's connection line: paused, online (and how) or not reachable.
/// Without an answer from a check it says only when it was last seen.
String deviceStatus(OverviewDevice device, String? route) {
  if (device.paused) return 'Paused';
  if (route == 'refused') return 'Does not let this device in';
  if (route != null && route != 'offline') {
    return 'Online${routeSuffix(route)}';
  }
  // The last confirmed contact, not a guess: a phone asleep or a computer
  // switched off was "last seen" at its last sync with this device.
  final seen = device.lastSeen;
  if (route == 'offline') {
    return seen == null
        ? 'Not reachable'
        : 'Not reachable · last seen ${deviceSinceLabel(seen)}';
  }
  return seen == null
      ? 'Not synced yet'
      : 'Last seen ${deviceSinceLabel(seen)}';
}

/// How [deviceStatus] writes a past time; frame tests pin it to one clock.
String Function(DateTime at) deviceSinceLabel = sinceLabel;

/// The start of a device's key, to tell two devices with one name apart (a
/// re-installed Mac keeps its name but gets a new key).
String shortDeviceId(String nodeId) =>
    nodeId.length <= 6 ? nodeId : nodeId.substring(0, 6);

/// The tone of the connection line.
SyncTone deviceTone(OverviewDevice device, String? route) =>
    !device.paused && !const {null, 'offline', 'refused'}.contains(route)
    ? SyncTone.good
    : SyncTone.quiet;

/// Tags and the vaults a device gets, for its card. A [twin] (two devices
/// with one name) also shows the start of its ID.
String deviceDetail(OverviewDevice device, {bool twin = false}) => [
  if (twin) 'ID ${shortDeviceId(device.nodeId)}',
  for (final tag in device.tags) '#$tag',
  [
    for (final link in device.links)
      link.kind == DeviceLinkKind.sync
          ? link.vaultName
          : '${link.vaultName} (shared)',
  ].join(', '),
].where((part) => part.isNotEmpty).join(' · ');

/// A device's data line: what failed, what waits, or its last sync.
String deviceState(OverviewDevice device) {
  final error = device.error;
  if (error != null) return 'Last try failed: $error';
  final pending = device.pending;
  if (pending > 0) return changesWaiting(pending);
  return linksState(device.links);
}

/// What is proven about [links] when nothing failed and nothing waits: only a
/// device that said it holds the same makes them "Synced".
String linksState(List<DeviceLink> links) {
  final met = [
    for (final link in links)
      if (link.lastSyncAt != null) link,
  ];
  if (met.isEmpty) return 'Not synced yet';
  if (met.any(
    (link) => link.kind == DeviceLinkKind.sync && link.confirms == false,
  )) {
    return 'Needs an app update';
  }
  final times = [for (final link in met) link.syncedAt];
  if (times.contains(null)) return 'Not confirmed yet';
  final latest = times.nonNulls.reduce((a, b) => b.isAfter(a) ? b : a);
  return 'Synced ${syncAgo(latest)}';
}

/// Which devices did not say that they hold the same.
String notConfirmedBy(List<String> devices) => devices.length == 1
    ? 'Not confirmed by ${devices.single}'
    : 'Not confirmed by ${devices.length} devices';

String? textOrNull(String text) => text.isEmpty ? null : text;

String _lower(String text) =>
    text.isEmpty ? text : text[0].toLowerCase() + text.substring(1);

/// How the last sync reached the device: on this network (the same router,
/// works with no internet), directly over the internet, or through a relay.
String routeSuffix(String? route) => switch (route) {
  'lan' => ' · on this network',
  'direct' => ' · direct',
  'relay' => ' · via relay',
  'bluetooth' => ' · over Bluetooth',
  _ => '',
};

/// A vault's state on its card: paused, syncing now, failed, or last sync.
String vaultStatus(
  OverviewVault vault,
  SyncOverview data,
  SyncActivityState? activity,
) {
  if (vault.paused) return 'Paused';
  final running = activity?.running[vault.name];
  if (running != null) return running;
  final failed = activity?.failed[vault.name];
  if (failed != null) return 'Last try failed: $failed';
  if (vault.onlyHere) return 'Only on this device';
  final waiting = data.filesWaiting(vault.id);
  final silent = data.unconfirmed(vault.id);
  final state = switch (data.lastSyncOf(vault.id)) {
    _ when waiting > 0 => changesWaiting(waiting),
    _ when silent.isNotEmpty => notConfirmedBy(silent),
    final at? when vault.deviceIds.isEmpty =>
      'Saved to Nextcloud ${syncAgo(at)}',
    final at? when !data.counted => 'Last synced ${syncAgo(at)}',
    final at? => 'Synced ${syncAgo(at)}',
    // A closed vault does not know when Nextcloud last had it.
    null when vault.cloudByApp || vault.cloud && !vault.active =>
      'On Nextcloud',
    null => 'Not synced yet',
  };
  return vault.active ? 'Open · ${_lower(state)}' : state;
}

SyncTone vaultTone(OverviewVault vault, SyncActivityState? activity) {
  if (vault.paused) return SyncTone.quiet;
  if (activity?.running.containsKey(vault.name) ?? false) {
    return SyncTone.busy;
  }
  if (activity?.failed.containsKey(vault.name) ?? false) return SyncTone.error;
  return SyncTone.quiet;
}

/// Whom a vault reaches, for its card.
String vaultDetail(OverviewVault vault) => [
  if (vault.syncDevices.isNotEmpty) vault.syncDevices.join(', '),
  if (vault.shareDevices.isNotEmpty)
    vault.shareDevices.length == 1
        ? 'shares to 1 device'
        : 'shares to ${vault.shareDevices.length} devices',
  if (vault.sharedFrom != null) 'shared from ${vault.sharedFrom}',
  if (vault.cloud) 'Nextcloud',
].join(' · ');

/// Picks a vault and offers it to [targets] that lack it.
Future<void> giveVaultTo(
  BuildContext context, {
  required SyncOverview data,
  required List<OverviewDevice> targets,
  required String title,
  required String everyone,
  required Future<int> Function(String vaultId, List<String> nodeIds) give,
}) async {
  final vaultId = await showAppSheet<String>(
    context,
    isScrollControlled: true,
    builder: (_) => GiveVaultSheet(
      data: data,
      targets: targets,
      title: title,
      everyone: everyone,
    ),
  );
  if (vaultId == null || !context.mounted) return;
  final reachable = [
    for (final device in GiveVaultSheet.lacking(targets, vaultId))
      if (device.links.any((link) => link.kind == DeviceLinkKind.sync))
        device.nodeId,
  ];
  var offered = 0;
  final done = await guarded(context, 'offer the vault', () async {
    offered = await give(vaultId, reachable);
    return true;
  });
  if (!done || !context.mounted) return;
  String devices(int n) => n == 1 ? '1 device' : '$n devices';
  showSnack(
    context,
    offered == reachable.length
        ? 'Offered to ${devices(offered)}. Each accepts it in '
              'Settings > Devices.'
        : 'Offered to ${devices(offered)} of ${reachable.length}; the '
              'others were not reachable. Try again when they are on.',
  );
}

// Frame: sync_give_vault_sheet
/// Picks a vault to give [targets] (a tag's devices, or one device). Returns
/// the vault id; devices already syncing it are left alone.
class GiveVaultSheet extends StatelessWidget {
  const GiveVaultSheet({
    super.key,
    required this.data,
    required this.targets,
    required this.title,
    required this.everyone,
  });

  final SyncOverview data;
  final List<OverviewDevice> targets;
  final String title;

  /// The line under a vault every target already has.
  final String everyone;

  static List<OverviewDevice> lacking(
    List<OverviewDevice> targets,
    String vaultId,
  ) => [
    for (final device in targets)
      if (!device.links.any(
        (link) => link.vaultId == vaultId && link.kind == DeviceLinkKind.sync,
      ))
        device,
  ];

  String? _note(OverviewVault vault) {
    final missing = lacking(targets, vault.id);
    if (missing.isEmpty) return null;
    final reachable = [
      for (final device in missing)
        if (device.links.any((link) => link.kind == DeviceLinkKind.sync))
          device.name,
    ];
    final unpaired = [
      for (final device in missing)
        if (!reachable.contains(device.name)) device.name,
    ];
    return [
      if (reachable.isNotEmpty) 'New for ${reachable.join(', ')}',
      if (unpaired.isNotEmpty) 'Pair ${unpaired.join(', ')} first',
    ].join(' · ');
  }

  bool _canGive(OverviewVault vault) => lacking(targets, vault.id).any(
    (device) => device.links.any((link) => link.kind == DeviceLinkKind.sync),
  );

  @override
  Widget build(BuildContext context) => AppSheet(
    title: title,
    subtitle: 'Each device gets it once it accepts.',
    children: [
      for (final vault in data.vaults)
        if (vault.sharedFrom == null)
          AppTile(
            icon: AppIcons.folder,
            title: vault.name,
            subtitle: _note(vault) ?? everyone,
            enabled: _canGive(vault),
            onTap: () => Navigator.pop(context, vault.id),
          ),
    ],
  );
}

// Frame: sync_vault_offer_sheet
/// A vault another device offered this one: accept it as a new vault, or
/// decline.
class VaultOfferSheet extends StatelessWidget {
  const VaultOfferSheet({super.key, required this.offer});

  final PendingVaultOffer offer;

  @override
  Widget build(BuildContext context) => AppSheet(
    title: offer.vaultName,
    subtitle: 'Offered by ${offer.fromName}',
    children: [
      AppTile(
        icon: Icons.download_outlined,
        title: 'Accept',
        subtitle: 'Adds it as a new vault in app storage and syncs it',
        onTap: () => Navigator.pop(context, true),
      ),
      AppTile(
        icon: AppIcons.close,
        title: 'Decline',
        subtitle: 'Nothing is added',
        onTap: () => Navigator.pop(context, false),
      ),
    ],
  );
}
