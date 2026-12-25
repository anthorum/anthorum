import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../p2p/peer_entry.dart';
import '../../p2p/sync_attention.dart';
import '../../p2p/sync_overview.dart';
import '../../p2p/sync_record.dart';
import '../../sync_notices.dart';
import '../app_icons.dart';
import '../constants.dart';
import '../ds/app_sheet.dart';
import '../ds/app_tile.dart';
import '../loading.dart';
import '../snack.dart';
import 'sync_detail_pages.dart';
import 'sync_waiting_page.dart';

export '../../p2p/sync_record.dart' show SyncRecordSize;
export 'sync_detail_pages.dart';
export 'sync_waiting_page.dart';

/// Tags offered on every device even before one is used.
const suggestedDeviceTags = ['family'];

/// Width from which the dashboard shows devices and vaults side by side.
const syncDashboardWideWidth = 840.0;

/// What the dashboard and its pages can do. Null hides the action.
class SyncActions {
  const SyncActions({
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
  });

  final Future<void> Function(String nodeId, List<String> tags) setTags;

  /// Pairs a new device with the open vault.
  final Future<void> Function()? addDevice;

  /// Syncs every vault shared with one device now; false on failure.
  final Future<bool> Function(String nodeId)? syncNow;

  /// Offers a vault to devices (SO.2); returns how many took the offer in.
  final Future<int> Function(String vaultId, List<String> nodeIds)? giveVault;

  /// Accepts (true) or declines a vault another device offered this one.
  final Future<void> Function(PendingVaultOffer offer, bool accept)?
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
  final Future<bool> Function(String vaultId)? syncVault;

  /// The copies sync kept of a vault's files.
  final Future<void> Function(String vaultId)? openVersions;

  /// Desktop only: the vault's folder in the file manager.
  final Future<void> Function(String vaultId)? openFolder;

  /// Files and size from the saved sync record; null when unknown.
  final Future<SyncRecordSize?> Function(String vaultId)? vaultSize;

  /// The files of a vault skipped here for their names.
  final List<String> Function(String vaultId)? skippedNames;
}

/// Settings > Devices: every vault and every paired device, Syncthing style.
/// Phones list one card per row with a Devices / Vaults switch; wide screens
/// show both as card grids side by side. A card opens its own page. The
/// activity card on top says what syncs now and which devices are online.
class SyncOverviewPage extends StatefulWidget {
  const SyncOverviewPage({
    super.key,
    required this.load,
    required this.actions,
    this.activity,
    this.thisDevice,
    this.attention,
  });

  final Future<SyncOverview> Function() load;
  final SyncActions actions;

  /// Live sync activity (app-wide); null shows only the last state.
  final ValueListenable<SyncActivityState>? activity;

  /// This device's name as others see it.
  final String? thisDevice;

  /// The "Needs you" list for the loaded data; null takes only what the data
  /// itself says.
  final List<SyncAttention> Function(SyncOverview data)? attention;

  @override
  State<SyncOverviewPage> createState() => _SyncOverviewPageState();
}

class _SyncOverviewPageState extends State<SyncOverviewPage> {
  /// The loaded data; a page opened from here follows it.
  final _latest = ValueNotifier<SyncOverview?>(null);
  SyncOverview? get _data => _latest.value;
  String? _tag;
  var _showVaults = false;

  /// Reachability per node id, filled in as the probes answer.
  final _online = <String, String>{};

  SyncActions get _actions => widget.actions;

  var _showAll = false;
  var _loads = 0;
  var _running = <String>{};
  Timer? _recheck;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _running = {...?widget.activity?.value.running.keys};
    widget.activity?.addListener(_changed);
    _recheck = Timer.periodic(
      const Duration(seconds: 60),
      (_) => unawaited(_reload(probe: true)),
    );
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(_reload(probe: true)),
    );
    unawaited(_reload(probe: true));
  }

  @override
  void dispose() {
    widget.activity?.removeListener(_changed);
    _recheck?.cancel();
    _lifecycle.dispose();
    _latest.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    final running = {...?widget.activity?.value.running.keys};
    final finished = _running.difference(running).isNotEmpty;
    _running = running;
    setState(() {});
    if (finished) unawaited(_reload());
  }

  Future<void> _reload({bool probe = false}) async {
    final load = ++_loads;
    final data = await widget.load();
    // A later reload has the newer data.
    if (!mounted) return;
    if (load == _loads) {
      setState(() {
        _latest.value = data;
        if (_tag != null && !data.tags.contains(_tag)) _tag = null;
      });
    } else if (!probe) {
      return;
    }
    final check = _actions.probe;
    if (!probe || check == null) return;
    for (final device in data.devices) {
      if (device.paused) continue;
      unawaited(
        check(device.nodeId).then((route) {
          if (mounted) setState(() => _online[device.nodeId] = route);
        }),
      );
    }
  }

  Future<void> _openDevice(OverviewDevice device) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SyncDevicePage(
          device: device,
          data: _data!,
          actions: _actions,
          route: _online[device.nodeId],
          knownTags: _knownTags,
        ),
      ),
    );
    await _reload();
  }

  Future<void> _openVault(OverviewVault vault) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SyncVaultPage(
          vault: vault,
          data: _data!,
          actions: _actions,
          online: _online,
          activity: widget.activity,
          latest: _latest,
          onChanged: _reload,
          knownTags: _knownTags,
        ),
      ),
    );
    await _reload();
  }

  List<String> get _knownTags =>
      {...suggestedDeviceTags, ...?_data?.tags}.toList()..sort();

  Future<void> _add() async {
    await _actions.addDevice!();
    await _reload(probe: true);
  }

  Future<void> _give(SyncOverview data, String tag) async {
    final targets = [
      for (final device in data.devices)
        if (device.tags.contains(tag)) device,
    ];
    await giveVaultTo(
      context,
      data: data,
      targets: targets,
      title: 'Give a vault to $tag',
      everyone: 'Every $tag device has it',
      give: _actions.giveVault!,
    );
    await _reload();
  }

  Future<void> _openSync() async {
    await _actions.openSync!();
    if (mounted) await _reload();
  }

  Future<void> _openActivity() async {
    await _actions.openActivity!();
    if (mounted) await _reload();
  }

  /// Where a "Needs you" row leads; null when it cannot be opened here.
  VoidCallback? _fix(SyncAttention item, SyncOverview data) {
    final device = data.devices
        .where((device) => device.nodeId == item.nodeId)
        .firstOrNull;
    final vault = data.vaults
        .where((vault) => vault.id == item.vaultId)
        .firstOrNull;
    switch (item.kind) {
      case SyncAttentionKind.offer:
        return _actions.answerOffer == null
            ? null
            : () => unawaited(_answer(item.offer!));
      case SyncAttentionKind.conflicts when device != null:
        return () => unawaited(_openDevice(device));
      case SyncAttentionKind.conflicts:
      case SyncAttentionKind.storage:
      case SyncAttentionKind.skippedNames:
        return _actions.openSync == null ? null : () => unawaited(_openSync());
      case SyncAttentionKind.failed:
      case SyncAttentionKind.neverSynced:
      case SyncAttentionKind.longUnseen:
      case SyncAttentionKind.twin:
        if (device != null) return () => unawaited(_openDevice(device));
        if (vault != null) return () => unawaited(_openVault(vault));
        return null;
    }
  }

  Future<void> _answer(PendingVaultOffer offer) async {
    final accept = await showAppSheet<bool>(
      context,
      builder: (_) => VaultOfferSheet(offer: offer),
    );
    if (accept == null || !mounted) return;
    await _actions.answerOffer!(offer, accept);
    if (!mounted) return;
    showSnack(
      context,
      accept
          ? '${offer.vaultName} added. It syncs with ${offer.fromName} now.'
          : 'Declined ${offer.vaultName}',
    );
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final appBar = AppBar(
      title: const Text('Devices'),
      actions: [
        if (_actions.openActivity != null)
          IconButton(
            tooltip: 'Activity',
            icon: const Icon(Icons.history),
            onPressed: () => unawaited(_openActivity()),
          ),
        if (_actions.addDevice != null)
          IconButton(
            tooltip: 'Add device',
            icon: const Icon(Icons.add),
            onPressed: () => unawaited(_add()),
          ),
      ],
    );
    if (data == null) {
      return Scaffold(
        appBar: appBar,
        body: const Center(child: LoadingIndicator()),
      );
    }
    final tags = data.tags;
    final devices = [
      for (final device in data.devices)
        if (_tag == null || device.tags.contains(_tag)) device,
    ];
    final reached = {
      for (final device in devices)
        for (final link in device.links) link.vaultId,
    };
    final vaults = [
      for (final vault in data.vaults)
        if (_tag == null || reached.contains(vault.id)) vault,
    ];
    final activity = widget.activity?.value;
    final wide = MediaQuery.sizeOf(context).width >= syncDashboardWideWidth;
    final needs = [
      for (final item
          in widget.attention?.call(data) ??
              syncAttention(data, now: DateTime.now().toUtc()))
        if (item.kind != SyncAttentionKind.offer ||
            _actions.answerOffer != null)
          item,
    ];
    final names = <String, int>{};
    for (final device in data.devices) {
      names[device.name] = (names[device.name] ?? 0) + 1;
    }
    final deviceCards = devices.isEmpty
        ? [
            const SyncCard(
              icon: AppIcons.syncManaged,
              title: 'No paired devices yet',
              detail: 'Add one with + to sync a vault without a server',
            ),
          ]
        : [
            for (final device in devices)
              SyncCard(
                icon: AppIcons.syncManaged,
                title: device.name,
                status: deviceStatus(device, _online[device.nodeId]),
                tone: deviceTone(device, _online[device.nodeId]),
                data: deviceState(device),
                dataTone: device.error == null
                    ? SyncTone.quiet
                    : SyncTone.error,
                detail: _orNull(
                  deviceDetail(device, twin: names[device.name]! > 1),
                ),
                onTap: () => unawaited(_openDevice(device)),
              ),
          ];
    final vaultCards = [
      for (final vault in vaults)
        SyncCard(
          icon: AppIcons.folder,
          title: vault.name,
          status: vaultStatus(vault, data, activity),
          tone: vaultTone(vault, activity),
          detail: _orNull(vaultDetail(vault)),
          onTap: () => unawaited(_openVault(vault)),
        ),
    ];
    return Scaffold(
      appBar: appBar,
      body: ListView(
        padding: const EdgeInsets.all(kSpace16),
        children: [
          SyncActivityCard(
            headline: syncHeadline(data, activity, needsYou: needs.length),
            showFailures: !needs.any(
              (item) => item.kind == SyncAttentionKind.failed,
            ),
            activity: activity,
            thisDevice: widget.thisDevice,
            devices: data.devices.length,
            online: _actions.probe == null
                ? null
                : _online.values.where((route) => route != 'offline').length,
          ),
          if (needs.isNotEmpty) ...[
            const SizedBox(height: kSpace8),
            Column(
              children: [
                for (final item in _showAll ? needs : needs.take(3))
                  AppTile(
                    icon: _attentionIcon(item.kind),
                    title: item.title,
                    subtitle: item.detail,
                    onTap: _fix(item, data),
                  ),
                if (!_showAll && needs.length > 3)
                  AppTile(
                    icon: Icons.expand_more,
                    title: 'Show all',
                    count: needs.length,
                    onTap: () => setState(() => _showAll = true),
                  ),
              ],
            ),
          ],
          if (tags.isNotEmpty) ...[
            const SizedBox(height: kSpace12),
            SingleChildScrollView(
              key: const ValueKey('sync-overview-tags'),
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: kSpace8,
                children: [
                  ChoiceChip(
                    label: Text('All · ${data.devices.length}'),
                    selected: _tag == null,
                    onSelected: (_) => setState(() => _tag = null),
                  ),
                  for (final tag in tags)
                    ChoiceChip(
                      label: Text(
                        '$tag · '
                        '${data.devices.where((d) => d.tags.contains(tag)).length}',
                      ),
                      selected: _tag == tag,
                      onSelected: (on) =>
                          setState(() => _tag = on ? tag : null),
                    ),
                ],
              ),
            ),
          ],
          if (_tag != null && _actions.giveVault != null) ...[
            const SizedBox(height: kSpace8),
            Row(
              children: [
                Flexible(
                  child: FilledButton.tonalIcon(
                    onPressed: () => unawaited(_give(data, _tag!)),
                    icon: const Icon(Icons.folder_shared_outlined),
                    label: Text(
                      'Give a vault to $_tag',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: kSpace12),
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: kSpace16,
              children: [
                Expanded(
                  child: _column('Devices', devices.length, deviceCards),
                ),
                Expanded(child: _column('Vaults', vaults.length, vaultCards)),
              ],
            )
          else ...[
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(
                  value: false,
                  icon: const Icon(AppIcons.syncManaged),
                  label: Text('Devices · ${devices.length}'),
                ),
                ButtonSegment(
                  value: true,
                  icon: const Icon(AppIcons.folder),
                  label: Text('Vaults · ${vaults.length}'),
                ),
              ],
              selected: {_showVaults},
              showSelectedIcon: false,
              onSelectionChanged: (pick) =>
                  setState(() => _showVaults = pick.single),
            ),
            const SizedBox(height: kSpace12),
            for (final card in _showVaults ? vaultCards : deviceCards)
              Padding(
                padding: const EdgeInsets.only(bottom: kSpace8),
                child: card,
              ),
          ],
        ],
      ),
    );
  }

  /// A titled column of cards, two per row.
  Widget _column(String title, int count, List<Widget> cards) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: kSpace8,
      children: [
        Text('$title · $count', style: theme.textTheme.titleMedium),
        for (var i = 0; i < cards.length; i += 2)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: kSpace8,
              children: [
                Expanded(child: cards[i]),
                Expanded(
                  child: i + 1 < cards.length
                      ? cards[i + 1]
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
      ],
    );
  }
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

IconData _attentionIcon(SyncAttentionKind kind) => switch (kind) {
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

/// What the top card says: the first of these that is true. "Synced" is the
/// oldest of the latest syncs among the vaults that have devices.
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
  final waiting = data.filesWaiting;
  if (waiting > 0) {
    return quiet(
      waiting == 1 ? '1 change waiting' : '$waiting changes waiting',
    );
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
  if (latest.contains(null)) return quiet('Not synced yet');
  if (latest.isEmpty) return quiet('Paused', AppIcons.syncPaused);
  final oldest = latest.nonNulls.reduce((a, b) => b.isBefore(a) ? b : a);
  return (
    icon: AppIcons.syncOk,
    title: 'Synced ${syncAgo(oldest)}',
    tone: SyncTone.good,
  );
}

/// The dashboard's notification area: vaults syncing now with their
/// progress, failures, this device's name and how many devices are online.
class SyncActivityCard extends StatelessWidget {
  const SyncActivityCard({
    super.key,
    required this.headline,
    required this.activity,
    required this.devices,
    this.showFailures = true,
    this.thisDevice,
    this.online,
  });

  final SyncHeadline headline;
  final SyncActivityState? activity;

  /// False when the "Needs you" list already says what failed.
  final bool showFailures;
  final int devices;
  final String? thisDevice;

  /// Devices that answered as online; null when nobody checked.
  final int? online;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final running = activity?.running ?? const {};
    final failed = showFailures
        ? activity?.failed ?? const <String, String>{}
        : const <String, String>{};
    final (:icon, :title, :tone) = headline;
    final devicesLine = online == null
        ? (devices == 1 ? '1 paired device' : '$devices paired devices')
        : '$online of $devices devices online';
    return Card(
      key: const ValueKey('sync-activity'),
      margin: EdgeInsets.zero,
      elevation: kElevation0,
      color: scheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(kSpace12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: kSpace12,
          children: [
            Icon(icon, color: toneColor(tone, scheme)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleSmall),
                  for (final MapEntry(key: vault, value: label)
                      in running.entries)
                    Text('$vault · $label', style: theme.textTheme.bodyMedium),
                  for (final MapEntry(key: vault, value: error)
                      in failed.entries)
                    if (!running.containsKey(vault))
                      Text(
                        '$vault: $error',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.error,
                        ),
                      ),
                  Text(
                    [
                      if (thisDevice != null) 'This device: $thisDevice',
                      devicesLine,
                    ].join(' · '),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A device's connection line: paused, online (and how) or not reachable.
/// Without an answer from a check it says only when it was last seen.
String deviceStatus(OverviewDevice device, String? route) {
  if (device.paused) return 'Paused';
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
  return seen == null ? 'Not seen yet' : 'Last seen ${deviceSinceLabel(seen)}';
}

/// How [deviceStatus] writes a past time; frame tests pin it to one clock.
String Function(DateTime at) deviceSinceLabel = sinceLabel;

/// [at] in this device's time: the clock time today, else day and month.
String sinceLabel(DateTime at, {DateTime? now}) {
  final local = at.toLocal();
  final today = (now ?? DateTime.now()).toLocal();
  if (local.year == today.year &&
      local.month == today.month &&
      local.day == today.day) {
    return '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${local.day} ${months[local.month - 1]}';
}

/// The start of a device's key, to tell two devices with one name apart (a
/// re-installed Mac keeps its name but gets a new key).
String shortDeviceId(String nodeId) =>
    nodeId.length <= 6 ? nodeId : nodeId.substring(0, 6);

/// The tone of the connection line.
SyncTone deviceTone(OverviewDevice device, String? route) =>
    !device.paused && route != null && route != 'offline'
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
  if (pending > 0) {
    return pending == 1 ? '1 change waiting' : '$pending changes waiting';
  }
  final seen = device.lastSeen;
  return seen == null ? 'Not synced yet' : 'Synced ${syncAgo(seen)}';
}

String? _orNull(String text) => text.isEmpty ? null : text;

String _lower(String text) =>
    text.isEmpty ? text : text[0].toLowerCase() + text.substring(1);

/// How the last sync reached the device: on this network (the same router,
/// works with no internet), directly over the internet, or through a relay.
String routeSuffix(String? route) => switch (route) {
  'lan' => ' · on this network',
  'direct' => ' · direct',
  'relay' => ' · via relay',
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
  final seen = data.lastSyncOf(vault.id);
  final state = seen == null ? 'Not synced yet' : 'Synced ${syncAgo(seen)}';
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

String syncAgo(DateTime at) {
  final elapsed = DateTime.now().toUtc().difference(at.toUtc());
  if (elapsed.inMinutes < 1) return 'just now';
  if (elapsed.inHours < 1) return '${elapsed.inMinutes} min ago';
  if (elapsed.inDays < 1) return '${elapsed.inHours} h ago';
  return '${elapsed.inDays} d ago';
}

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
  final offered = await give(vaultId, reachable);
  if (!context.mounted) return;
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
