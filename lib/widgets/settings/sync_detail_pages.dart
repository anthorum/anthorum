import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../p2p/sync_overview.dart';
import '../../sync_notices.dart';
import '../app_icons.dart';
import '../constants.dart';
import '../remove_asks.dart';
import '../ds/app_section.dart';
import '../ds/app_tile.dart';
import '../snack.dart';
import 'sync_overview_page.dart';

/// One paired device, opened from its dashboard card: the vaults it gets
/// and does not get, Sync now, Rename, Pause and Remove, and its tags.
class SyncDevicePage extends StatefulWidget {
  const SyncDevicePage({
    super.key,
    required this.device,
    required this.data,
    required this.actions,
    required this.knownTags,
    this.route,
  });

  final OverviewDevice device;
  final SyncOverview data;
  final SyncActions actions;
  final List<String> knownTags;

  /// How the device is reachable now, when the dashboard checked.
  final String? route;

  @override
  State<SyncDevicePage> createState() => _SyncDevicePageState();
}

class _SyncDevicePageState extends State<SyncDevicePage> {
  final _newTag = TextEditingController();
  late String _name = widget.device.name;
  late bool _paused = widget.device.paused;
  late List<String> _tags = [...widget.device.tags];
  late final List<String> _known = {
    ...widget.knownTags,
    ...widget.device.tags,
  }.toList()..sort();
  bool _busy = false;

  OverviewDevice get device => widget.device;
  SyncActions get actions => widget.actions;

  @override
  void dispose() {
    _newTag.dispose();
    super.dispose();
  }

  Future<void> _saveTags(List<String> tags) async {
    setState(() => _tags = tags);
    await actions.setTags(device.nodeId, tags);
  }

  Future<void> _toggle(String tag, bool on) => _saveTags([
    for (final item in _known)
      if (item == tag ? on : _tags.contains(item)) item,
  ]);

  Future<void> _addTag(String raw) async {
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
    setState(() => _busy = true);
    final ok = await actions.syncNow!(device.nodeId);
    if (!mounted) return;
    setState(() => _busy = false);
    showSnack(context, ok ? 'Synced with $_name' : 'Sync failed');
  }

  Future<void> _rename() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => RenameDeviceDialog(name: _name),
    );
    if (name == null || name == _name || !mounted) return;
    await actions.rename!(device.nodeId, name);
    if (mounted) setState(() => _name = name);
  }

  Future<void> _pause() async {
    final paused = !_paused;
    await actions.pauseDevice!(device.nodeId, paused);
    if (!mounted) return;
    setState(() => _paused = paused);
    showSnack(context, paused ? 'Paused $_name' : 'Resumed $_name');
  }

  Future<void> _remove() async {
    final sure = await confirmRemoveDevice(context, _name, [
      for (final link in device.links)
        if (link.kind == DeviceLinkKind.sync) link.vaultName,
    ]);
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    await actions.remove!(device.nodeId);
    if (!mounted) return;
    showSnack(context, 'Removed $_name');
    Navigator.of(context).pop();
  }

  Future<void> _give() => giveVaultTo(
    context,
    data: widget.data,
    targets: [device],
    title: 'Give a vault to $_name',
    everyone: '$_name has it',
    give: actions.giveVault!,
  );

  static String linkState(DeviceLink link) {
    switch (link.kind) {
      case DeviceLinkKind.shareTo:
        return link.shares.length == 1
            ? 'Gets 1 share from this vault'
            : 'Gets ${link.shares.length} shares from this vault';
      case DeviceLinkKind.shareFrom:
        return 'Sends you this shared space';
      case DeviceLinkKind.sync:
        return link.error != null
            ? 'Last try failed: ${link.error}'
            : link.pending > 0
            ? '${link.pending} changes waiting'
            : link.lastSyncAt == null
            ? 'Not synced yet'
            : 'Synced ${syncAgo(link.lastSyncAt!)}${routeSuffix(link.route)}';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final syncs = device.links.any((link) => link.kind == DeviceLinkKind.sync);
    final shown = OverviewDevice(
      nodeId: device.nodeId,
      name: _name,
      tags: _tags,
      links: device.links,
      missing: device.missing,
      paused: _paused,
      pairedAt: device.pairedAt,
    );
    final tone = deviceTone(shown, widget.route);
    return Scaffold(
      appBar: AppBar(title: Text(_name)),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: kSpace8),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: kSpace16,
              vertical: kSpace8,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  deviceStatus(shown, widget.route),
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: toneColor(tone, theme.colorScheme),
                  ),
                ),
                Text(
                  deviceState(shown),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: toneColor(
                      shown.error == null ? SyncTone.quiet : SyncTone.error,
                      theme.colorScheme,
                    ),
                  ),
                ),
              ],
            ),
          ),
          AppSection(
            title: 'Vaults',
            divider: false,
            children: [
              for (final link in device.links)
                AppTile(
                  icon: link.kind == DeviceLinkKind.sync
                      ? AppIcons.sync
                      : Icons.share_outlined,
                  title: link.vaultName,
                  subtitle: linkState(link),
                ),
              if (device.missing.isNotEmpty)
                AppTile(
                  icon: AppIcons.syncOff,
                  title: 'Not on $_name',
                  subtitle: device.missing.join(', '),
                ),
              if (actions.giveVault != null &&
                  syncs &&
                  device.missing.isNotEmpty)
                AppTile(
                  icon: Icons.folder_shared_outlined,
                  title: 'Give a vault',
                  subtitle: 'It asks to accept, then syncs',
                  enabled: !_busy && !_paused,
                  onTap: () => unawaited(_give()),
                ),
            ],
          ),
          AppSection(
            title: 'Device',
            children: [
              if (actions.syncNow != null && device.syncsOpenVault)
                AppTile(
                  icon: AppIcons.syncBusy,
                  title: 'Sync now',
                  enabled: !_busy && !_paused,
                  onTap: () => unawaited(_syncNow()),
                ),
              if (actions.rename != null)
                AppTile(
                  icon: AppIcons.edit,
                  title: 'Rename',
                  subtitle: 'Only on this device',
                  enabled: !_busy,
                  onTap: () => unawaited(_rename()),
                ),
              if (actions.pauseDevice != null)
                AppTile(
                  icon: _paused ? AppIcons.sync : AppIcons.syncPaused,
                  title: _paused ? 'Resume syncing' : 'Pause syncing',
                  subtitle: _paused
                      ? 'Syncs again in every vault'
                      : 'Stops syncing in every vault until you resume',
                  enabled: !_busy,
                  onTap: () => unawaited(_pause()),
                ),
              if (actions.remove != null && syncs)
                AppTile(
                  icon: AppIcons.delete,
                  title: 'Remove device',
                  subtitle: 'Unpairs it from every vault',
                  enabled: !_busy,
                  onTap: () => unawaited(_remove()),
                ),
            ],
          ),
          AppSection(
            title: 'Tags',
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: kSpace16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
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
                    // Of its own: else a screen reader reads the heading as
                    // part of the field, and its tap lands on the chips.
                    Semantics(
                      container: true,
                      child: TextField(
                        controller: _newTag,
                        decoration: const InputDecoration(labelText: 'New tag'),
                        textInputAction: TextInputAction.done,
                        onSubmitted: (value) => unawaited(_addTag(value)),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One vault, opened from its dashboard card: its devices, Add device and
/// Pause.
class SyncVaultPage extends StatefulWidget {
  const SyncVaultPage({
    super.key,
    required this.vault,
    required this.data,
    required this.actions,
    required this.knownTags,
    this.online = const {},
    this.activity,
  });

  final OverviewVault vault;
  final SyncOverview data;
  final SyncActions actions;
  final List<String> knownTags;
  final Map<String, String> online;
  final ValueListenable<SyncActivityState>? activity;

  @override
  State<SyncVaultPage> createState() => _SyncVaultPageState();
}

class _SyncVaultPageState extends State<SyncVaultPage> {
  late bool _paused = widget.vault.paused;

  OverviewVault get vault => widget.vault;

  Future<void> _pause() async {
    final paused = !_paused;
    await widget.actions.pauseVault!(vault.id, paused);
    if (!mounted) return;
    setState(() => _paused = paused);
    showSnack(
      context,
      paused ? 'Paused ${vault.name}' : 'Resumed ${vault.name}',
    );
  }

  Future<void> _openDevice(OverviewDevice device) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SyncDevicePage(
        device: device,
        data: widget.data,
        actions: widget.actions,
        route: widget.online[device.nodeId],
        knownTags: widget.knownTags,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shown = OverviewVault(
      id: vault.id,
      name: vault.name,
      active: vault.active,
      syncDevices: vault.syncDevices,
      shareDevices: vault.shareDevices,
      sharedFrom: vault.sharedFrom,
      cloud: vault.cloud,
      paused: _paused,
      deviceIds: vault.deviceIds,
    );
    final activity = widget.activity?.value;
    final devices = [
      for (final device in widget.data.devices)
        for (final link in device.links)
          if (link.vaultId == vault.id) (device, link),
    ];
    final canAdd = widget.actions.addDevice != null && vault.active;
    return Scaffold(
      appBar: AppBar(title: Text(vault.name)),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: kSpace8),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: kSpace16,
              vertical: kSpace8,
            ),
            child: Text(
              vaultStatus(shown, widget.data, activity),
              style: theme.textTheme.bodyLarge?.copyWith(
                color: toneColor(vaultTone(shown, activity), theme.colorScheme),
              ),
            ),
          ),
          AppSection(
            title: 'Devices',
            divider: false,
            children: [
              for (final (device, link) in devices)
                AppTile(
                  icon: AppIcons.syncManaged,
                  title: device.name,
                  subtitle: device.paused
                      ? 'Paused'
                      : _SyncDevicePageState.linkState(link),
                  chevron: true,
                  onTap: () => unawaited(_openDevice(device)),
                ),
              if (widget.actions.addDevice != null)
                AppTile(
                  icon: Icons.add,
                  title: 'Add device',
                  subtitle: canAdd
                      ? 'Show or scan a pairing code'
                      : 'Open ${vault.name} first, or give it from a '
                            "device's page",
                  enabled: canAdd,
                  onTap: () => unawaited(widget.actions.addDevice!()),
                ),
            ],
          ),
          if (widget.actions.pauseVault != null && vault.sharedFrom == null)
            AppSection(
              title: 'Vault',
              children: [
                AppTile(
                  icon: _paused ? AppIcons.sync : AppIcons.syncPaused,
                  title: _paused ? 'Resume syncing' : 'Pause syncing',
                  subtitle: _paused
                      ? 'Syncs again with its devices'
                      : 'Stops syncing with every device until you resume',
                  onTap: () => unawaited(_pause()),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// Renames a paired device on this one (the other device keeps its name).
class RenameDeviceDialog extends StatefulWidget {
  const RenameDeviceDialog({super.key, required this.name});

  final String name;

  @override
  State<RenameDeviceDialog> createState() => _RenameDeviceDialogState();
}

class _RenameDeviceDialogState extends State<RenameDeviceDialog> {
  late final _name = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done() {
    final name = _name.text.trim();
    Navigator.pop(context, name.isEmpty ? null : name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Rename device'),
    content: TextField(
      controller: _name,
      autofocus: true,
      decoration: const InputDecoration(
        labelText: 'Name',
        border: kFieldBorder,
      ),
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _done(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _done, child: const Text('Rename')),
    ],
  );
}
