import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../p2p/peer_entry.dart';
import '../../p2p/sync_overview.dart';
import '../app_icons.dart';
import '../constants.dart';
import '../ds/app_section.dart';
import '../ds/app_sheet.dart';
import '../ds/app_tile.dart';
import '../loading.dart';
import '../snack.dart';

/// Tags offered on every device even before one is used.
const suggestedDeviceTags = ['family'];

/// Every vault and every paired device on one screen, Syncthing style: what
/// syncs with what, what each device does not get, last sync, and device tags.
class SyncOverviewPage extends StatefulWidget {
  const SyncOverviewPage({
    super.key,
    required this.load,
    required this.onSetTags,
    this.onPair,
    this.onSyncNow,
    this.onGiveVault,
    this.onAnswerOffer,
  });

  final Future<SyncOverview> Function() load;
  final Future<void> Function(String nodeId, List<String> tags) onSetTags;

  /// Opens pairing for the open vault; null hides the button.
  final Future<void> Function()? onPair;

  /// Syncs the open vault with one device now; returns false on failure.
  final Future<bool> Function(String nodeId)? onSyncNow;

  /// Offers a vault to devices (SO.2); returns how many took the offer in.
  final Future<int> Function(String vaultId, List<String> nodeIds)? onGiveVault;

  /// Accepts (true) or declines a vault another device offered this one.
  final Future<void> Function(PendingVaultOffer offer, bool accept)?
  onAnswerOffer;

  @override
  State<SyncOverviewPage> createState() => _SyncOverviewPageState();
}

class _SyncOverviewPageState extends State<SyncOverviewPage> {
  SyncOverview? _data;
  String? _tag;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final data = await widget.load();
    if (!mounted) return;
    setState(() {
      _data = data;
      if (_tag != null && !data.tags.contains(_tag)) _tag = null;
    });
  }

  Future<void> _openDevice(OverviewDevice device, List<String> known) async {
    await showAppSheet<void>(
      context,
      isScrollControlled: true,
      builder: (_) => SyncDeviceSheet(
        device: device,
        knownTags: known,
        onSetTags: (tags) => widget.onSetTags(device.nodeId, tags),
        onSyncNow: widget.onSyncNow == null || !device.syncsOpenVault
            ? null
            : () => widget.onSyncNow!(device.nodeId),
      ),
    );
    await _reload();
  }

  Future<void> _pair() async {
    await widget.onPair!();
    await _reload();
  }

  Future<void> _give(SyncOverview data, String tag) async {
    final vaultId = await showAppSheet<String>(
      context,
      isScrollControlled: true,
      builder: (_) => GiveVaultSheet(data: data, tag: tag),
    );
    if (vaultId == null || !mounted) return;
    final targets = [
      for (final device in data.lacking(tag, vaultId))
        if (device.links.any((link) => link.kind == DeviceLinkKind.sync))
          device.nodeId,
    ];
    final offered = await widget.onGiveVault!(vaultId, targets);
    if (!mounted) return;
    showSnack(
      context,
      offered == targets.length
          ? 'Offered to ${_devices(offered)}. Each accepts it in '
                'Settings > Devices.'
          : 'Offered to ${_devices(offered)} of ${targets.length}; the '
                'others were not reachable. Try again when they are on.',
    );
    await _reload();
  }

  static String _devices(int n) => n == 1 ? '1 device' : '$n devices';

  Future<void> _answer(PendingVaultOffer offer) async {
    final accept = await showAppSheet<bool>(
      context,
      builder: (_) => VaultOfferSheet(offer: offer),
    );
    if (accept == null || !mounted) return;
    await widget.onAnswerOffer!(offer, accept);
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
    final theme = Theme.of(context);
    final data = _data;
    if (data == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Sync overview')),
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
    final known = {...suggestedDeviceTags, ...tags}.toList()..sort();
    return Scaffold(
      appBar: AppBar(title: const Text('Sync overview')),
      body: ListView(
        padding: const EdgeInsets.symmetric(
          horizontal: kSpace8,
          vertical: kSpace8,
        ),
        children: [
          Padding(
            padding: const EdgeInsets.all(kSpace8),
            child: Text(
              'What syncs with which device. Vaults sync while Anthorum runs '
              'on both devices, open or not.',
              style: theme.textTheme.bodyMedium,
            ),
          ),
          if (tags.isNotEmpty)
            SingleChildScrollView(
              key: const ValueKey('sync-overview-tags'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: kSpace8),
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
          if (data.offers.isNotEmpty && widget.onAnswerOffer != null)
            AppSection(
              title: 'Offered to this device',
              divider: false,
              children: [
                for (final offer in data.offers)
                  AppTile(
                    icon: Icons.move_to_inbox_outlined,
                    title: offer.vaultName,
                    subtitle: 'From ${offer.fromName} · tap to answer',
                    onTap: () => unawaited(_answer(offer)),
                  ),
              ],
            ),
          AppSection(
            title: 'Devices',
            divider: data.offers.isNotEmpty && widget.onAnswerOffer != null,
            children: [
              if (devices.isEmpty)
                const AppTile(
                  icon: AppIcons.syncManaged,
                  title: 'No paired devices yet',
                  subtitle: 'Pair one to sync a vault without a server',
                ),
              for (final device in devices)
                AppTile(
                  icon: AppIcons.syncManaged,
                  title: device.name,
                  subtitle: deviceSummary(device),
                  onTap: () => unawaited(_openDevice(device, known)),
                ),
            ],
          ),
          AppSection(
            title: 'Vaults',
            children: [
              for (final vault in vaults)
                AppTile(
                  icon: AppIcons.folder,
                  title: vault.name,
                  subtitle: vaultSummary(vault),
                ),
            ],
          ),
          if (widget.onPair != null ||
              (_tag != null && widget.onGiveVault != null))
            Padding(
              padding: const EdgeInsets.all(kSpace8),
              child: Row(
                spacing: kSpace8,
                children: [
                  // Flexible: on a narrow phone the labels shorten rather
                  // than wrap the buttons onto a second row.
                  if (_tag != null && widget.onGiveVault != null)
                    Flexible(
                      child: FilledButton.tonalIcon(
                        onPressed: () => unawaited(_give(data, _tag!)),
                        icon: const Icon(Icons.folder_shared_outlined),
                        label: const Text(
                          'Give a vault',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  if (widget.onPair != null)
                    Flexible(
                      child: _tag != null && widget.onGiveVault != null
                          ? TextButton(
                              onPressed: () => unawaited(_pair()),
                              child: const Text(
                                'Pair a device',
                                overflow: TextOverflow.ellipsis,
                              ),
                            )
                          : FilledButton.tonalIcon(
                              onPressed: () => unawaited(_pair()),
                              icon: const Icon(Icons.add),
                              label: const Text('Pair a device'),
                            ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Two lines: the device's state, then its tags and what it gets.
String deviceSummary(OverviewDevice device) {
  final gets = [
    for (final link in device.links)
      link.kind == DeviceLinkKind.sync
          ? link.vaultName
          : '${link.vaultName} (shared)',
  ];
  return [
    deviceState(device),
    [for (final tag in device.tags) '#$tag', gets.join(', ')].join(' · '),
  ].join('\n');
}

/// The device's sync state as one line.
String deviceState(OverviewDevice device) {
  final error = device.error;
  if (error != null) return 'Last try failed: $error';
  final pending = device.pending;
  if (pending > 0) {
    return pending == 1 ? '1 change waiting' : '$pending changes waiting';
  }
  final seen = device.lastSeen;
  if (seen == null) return 'Not synced yet';
  final route = device.links
      .where((link) => link.lastSyncAt == seen)
      .firstOrNull
      ?.route;
  return 'Synced ${syncAgo(seen)}${routeSuffix(route)}';
}

/// How the last sync reached the device: on this network (the same router,
/// works with no internet), directly over the internet, or through a relay.
String routeSuffix(String? route) => switch (route) {
  'lan' => ' · on this network',
  'direct' => ' · direct',
  'relay' => ' · via relay',
  _ => '',
};

/// One line saying whom a vault reaches.
String vaultSummary(OverviewVault vault) {
  final parts = <String>[
    if (vault.active) 'Open',
    if (vault.syncDevices.isNotEmpty)
      'Syncs with ${vault.syncDevices.join(', ')}',
    if (vault.shareDevices.isNotEmpty)
      vault.shareDevices.length == 1
          ? 'Shares to 1 device'
          : 'Shares to ${vault.shareDevices.length} devices',
    if (vault.sharedFrom != null) 'Shared from ${vault.sharedFrom}',
    if (vault.cloud) 'Nextcloud',
    if (vault.onlyHere) 'Only on this device',
  ];
  return parts.join(' · ');
}

String syncAgo(DateTime at) {
  final elapsed = DateTime.now().toUtc().difference(at.toUtc());
  if (elapsed.inMinutes < 1) return 'just now';
  if (elapsed.inHours < 1) return '${elapsed.inMinutes} min ago';
  if (elapsed.inDays < 1) return '${elapsed.inHours} h ago';
  return '${elapsed.inDays} d ago';
}

/// One device: each vault it gets with its state, the vaults it does not get,
/// its tags, and Sync now for the open vault.
class SyncDeviceSheet extends StatefulWidget {
  const SyncDeviceSheet({
    super.key,
    required this.device,
    required this.knownTags,
    required this.onSetTags,
    this.onSyncNow,
  });

  final OverviewDevice device;
  final List<String> knownTags;
  final Future<void> Function(List<String> tags) onSetTags;
  final Future<bool> Function()? onSyncNow;

  @override
  State<SyncDeviceSheet> createState() => _SyncDeviceSheetState();
}

class _SyncDeviceSheetState extends State<SyncDeviceSheet> {
  final _newTag = TextEditingController();
  late List<String> _tags = [...widget.device.tags];
  late final List<String> _known = {
    ...widget.knownTags,
    ...widget.device.tags,
  }.toList()..sort();
  bool _syncing = false;

  @override
  void dispose() {
    _newTag.dispose();
    super.dispose();
  }

  Future<void> _save(List<String> tags) async {
    setState(() => _tags = tags);
    await widget.onSetTags(tags);
  }

  Future<void> _toggle(String tag, bool on) => _save([
    for (final item in _known)
      if (item == tag ? on : _tags.contains(item)) item,
  ]);

  Future<void> _add(String raw) async {
    final tag = normalizeDeviceTag(raw);
    _newTag.clear();
    if (tag.isEmpty) return;
    if (!_known.contains(tag)) {
      setState(
        () => _known
          ..add(tag)
          ..sort(),
      );
    }
    await _toggle(tag, true);
  }

  Future<void> _syncNow() async {
    setState(() => _syncing = true);
    final ok = await widget.onSyncNow!();
    if (!mounted) return;
    setState(() => _syncing = false);
    showSnack(
      context,
      ok ? 'Synced with ${widget.device.name}' : 'Sync failed',
    );
  }

  static String _linkState(DeviceLink link) {
    switch (link.kind) {
      case DeviceLinkKind.shareTo:
        return link.shares.length == 1
            ? 'Gets 1 share from this vault'
            : 'Gets ${link.shares.length} shares from this vault';
      case DeviceLinkKind.shareFrom:
        return 'Sends you this shared space';
      case DeviceLinkKind.sync:
        final state = link.error != null
            ? 'Last try failed: ${link.error}'
            : link.pending > 0
            ? '${link.pending} changes waiting'
            : link.lastSyncAt == null
            ? 'Not synced yet'
            : 'Synced ${syncAgo(link.lastSyncAt!)}${routeSuffix(link.route)}';
        return state;
    }
  }

  @override
  Widget build(BuildContext context) {
    final device = widget.device;
    return AppSheet(
      title: device.name,
      subtitle: deviceState(device),
      children: [
        for (final link in device.links)
          AppTile(
            icon: link.kind == DeviceLinkKind.sync
                ? AppIcons.sync
                : Icons.share_outlined,
            title: link.vaultName,
            subtitle: _linkState(link),
          ),
        if (device.missing.isNotEmpty)
          AppTile(
            icon: AppIcons.syncOff,
            title: 'Not on ${device.name}',
            subtitle: device.missing.join(', '),
          ),
        if (widget.onSyncNow != null)
          AppTile(
            icon: AppIcons.syncBusy,
            title: 'Sync now',
            enabled: !_syncing,
            onTap: () => unawaited(_syncNow()),
          ),
        AppSection(
          title: 'Tags',
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: kSpace8,
                children: [
                  for (final tag in _known)
                    FilterChip(
                      label: Text(tag),
                      selected: _tags.contains(tag),
                      onSelected: (on) => unawaited(_toggle(tag, on)),
                    ),
                ],
              ),
            ),
            const SizedBox(height: kSpace8),
            TextField(
              controller: _newTag,
              decoration: const InputDecoration(labelText: 'New tag'),
              textInputAction: TextInputAction.done,
              onSubmitted: (value) => unawaited(_add(value)),
            ),
          ],
        ),
      ],
    );
  }
}

/// Picks a vault to give every device with one tag (SO.2). Returns the vault
/// id; devices already syncing it are left alone.
class GiveVaultSheet extends StatelessWidget {
  const GiveVaultSheet({super.key, required this.data, required this.tag});

  final SyncOverview data;
  final String tag;

  String? _note(OverviewVault vault) {
    final lacking = data.lacking(tag, vault.id);
    if (lacking.isEmpty) return null;
    final reachable = [
      for (final device in lacking)
        if (device.links.any((link) => link.kind == DeviceLinkKind.sync))
          device.name,
    ];
    final unpaired = [
      for (final device in lacking)
        if (!reachable.contains(device.name)) device.name,
    ];
    return [
      if (reachable.isNotEmpty) 'New for ${reachable.join(', ')}',
      if (unpaired.isNotEmpty) 'Pair ${unpaired.join(', ')} first',
    ].join(' · ');
  }

  bool _canGive(OverviewVault vault) => data
      .lacking(tag, vault.id)
      .any(
        (device) =>
            device.links.any((link) => link.kind == DeviceLinkKind.sync),
      );

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'Give a vault to $tag',
    subtitle: 'Each device gets it once it accepts.',
    children: [
      for (final vault in data.vaults)
        if (vault.sharedFrom == null)
          AppTile(
            icon: AppIcons.folder,
            title: vault.name,
            subtitle: _note(vault) ?? 'Every $tag device has it',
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
