import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../p2p/sync_overview.dart';
import '../app_icons.dart';
import '../constants.dart';
import '../remove_asks.dart';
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
    this.onRemove,
  });

  final Future<SyncOverview> Function() load;
  final Future<void> Function(String nodeId, List<String> tags) onSetTags;

  /// Opens pairing for the open vault; null hides the button.
  final Future<void> Function()? onPair;

  /// Syncs the open vault with one device now; returns false on failure.
  final Future<bool> Function(String nodeId)? onSyncNow;

  /// Unpairs a device from every vault it syncs; null hides Remove device.
  final Future<void> Function(String nodeId)? onRemove;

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
        onRemove: widget.onRemove == null
            ? null
            : () => widget.onRemove!(device.nodeId),
      ),
    );
    await _reload();
  }

  Future<void> _pair() async {
    await widget.onPair!();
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
              'What syncs with which device. A vault syncs with its devices '
              'while it is open in Anthorum on both.',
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
          AppSection(
            title: 'Devices',
            divider: false,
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
          if (widget.onPair != null)
            Padding(
              padding: const EdgeInsets.all(kSpace8),
              child: Row(
                children: [
                  FilledButton.tonalIcon(
                    onPressed: () => unawaited(_pair()),
                    icon: const Icon(Icons.add),
                    label: const Text('Pair a device'),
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
  final relay = device.links.any(
    (link) => link.lastSyncAt == seen && link.route == 'relay',
  );
  return 'Synced ${syncAgo(seen)}${relay ? ' · via relay' : ''}';
}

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
/// its tags, Sync now for the open vault, and Remove device.
class SyncDeviceSheet extends StatefulWidget {
  const SyncDeviceSheet({
    super.key,
    required this.device,
    required this.knownTags,
    required this.onSetTags,
    this.onSyncNow,
    this.onRemove,
  });

  final OverviewDevice device;
  final List<String> knownTags;
  final Future<void> Function(List<String> tags) onSetTags;
  final Future<bool> Function()? onSyncNow;

  /// Unpairs the device from every vault it syncs; shown only when it syncs
  /// one.
  final Future<void> Function()? onRemove;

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

  Future<void> _remove(List<String> synced) async {
    if (!await confirmRemoveDevice(context, widget.device.name, synced) ||
        !mounted) {
      return;
    }
    setState(() => _syncing = true);
    await widget.onRemove!();
    if (!mounted) return;
    showSnack(context, 'Removed ${widget.device.name}');
    Navigator.of(context).pop();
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
            : 'Synced ${syncAgo(link.lastSyncAt!)}';
        return link.active ? state : '$state · syncs when open';
    }
  }

  @override
  Widget build(BuildContext context) {
    final device = widget.device;
    final synced = [
      for (final link in device.links)
        if (link.kind == DeviceLinkKind.sync) link.vaultName,
    ];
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
        if (widget.onRemove != null && synced.isNotEmpty)
          AppTile(
            icon: AppIcons.delete,
            title: 'Remove device',
            subtitle: 'Stops syncing ${synced.join(', ')} with it',
            enabled: !_syncing,
            onTap: () => unawaited(_remove(synced)),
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
