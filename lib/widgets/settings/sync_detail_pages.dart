// Surface: settingsSync
import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart' show sizeInWords;
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../p2p/sync_overview.dart';
import '../../p2p/sync_record.dart' show SyncRecordSize;
import '../../sync_notices.dart';

import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/remove_asks.dart';
import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/snack.dart';

import 'sync_waiting_page.dart';
import 'bluetooth_tiles.dart';
import 'sync_parts.dart';

String _routeWords(String? route) => switch (route) {
  'lan' => 'On this network',
  'direct' => 'Direct',
  'relay' => 'Via relay',
  'bluetooth' => 'Over Bluetooth',
  'offline' => 'Not reachable',
  'refused' => 'Does not let this device in',
  'online' => 'Online',
  _ => 'Not checked',
};

Future<void> _openWaiting(
  BuildContext context,
  SyncOverview data,
  List<SyncWaitingFile> files,
) {
  final names = [for (final device in data.devices) device.name];
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SyncWaitingPage(
        files: files,
        deviceNames: {
          for (final device in data.devices)
            device.nodeId: names.where((n) => n == device.name).length > 1
                ? '${device.name} (${shortDeviceId(device.nodeId)})'
                : device.name,
        },
        vaultNames: {for (final vault in data.vaults) vault.id: vault.name},
      ),
    ),
  );
}

// Frame: sync_device_page
/// One paired device, opened from its dashboard card: the vaults it gets
/// and does not get, what waits for it, its history, Sync now, Rename, Pause
/// and Remove, its tags and details.
class SyncDevicePage extends StatefulWidget {
  const SyncDevicePage({
    super.key,
    required this.device,
    required this.data,
    required this.actions,
    required this.knownTags,
    this.route,
    this.latest,
    this.onChanged,
    this.activity,
    this.onAdd,
  });

  final OverviewDevice device;
  final SyncOverview data;
  final SyncActions actions;
  final List<String> knownTags;

  /// Newer data than [data], how to load it, and the syncs that run: after
  /// one it is loaded again.
  final ValueListenable<SyncOverview?>? latest;
  final Future<void> Function()? onChanged;
  final ValueListenable<SyncActivityState>? activity;

  /// How the device is reachable now, when the dashboard checked.
  final String? route;

  /// Opens the Add page of a box; null offers the picked box at once.
  final Future<void> Function(String vaultId)? onAdd;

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

  SyncOverview get data => widget.latest?.value ?? widget.data;
  OverviewDevice get device =>
      data.devices
          .where((device) => device.nodeId == widget.device.nodeId)
          .firstOrNull ??
      widget.device;
  SyncActions get actions => widget.actions;
  var _running = <String>{};

  @override
  void initState() {
    super.initState();
    _running = {...?widget.activity?.value.running.keys};
    widget.activity?.addListener(_synced);
    widget.latest?.addListener(_refresh);
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _synced() {
    final running = {...?widget.activity?.value.running.keys};
    final finished = _running.difference(running).isNotEmpty;
    _running = running;
    if (finished) unawaited(_reload());
  }

  Future<void> _reload() async {
    if (mounted) await widget.onChanged?.call();
  }

  @override
  void dispose() {
    widget.activity?.removeListener(_synced);
    widget.latest?.removeListener(_refresh);
    _newTag.dispose();
    super.dispose();
  }

  Future<void> _saveTags(List<String> tags) async {
    final before = _tags;
    setState(() => _tags = tags);
    final saved = await guarded(context, 'save the tags', () async {
      await actions.setTags(device.nodeId, tags);
      return true;
    });
    if (!saved && mounted) setState(() => _tags = before);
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
    await guarded(context, 'sync with $_name', () async {
      final why = await actions.syncNow!(device.nodeId);
      if (mounted) {
        showSnack(context, why ?? 'Sync with $_name finished');
      }
      return true;
    });
    if (mounted) setState(() => _busy = false);
    await _reload();
  }

  Future<void> _copyId() async {
    await copyText(context, device.nodeId, said: 'ID copied');
  }

  Future<void> _rename() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => RenameDeviceDialog(name: _name),
    );
    if (name == null || name == _name || !mounted) return;
    final kept = await guarded(context, 'rename $_name', () async {
      await actions.rename!(device.nodeId, name);
      return true;
    });
    if (kept && mounted) setState(() => _name = name);
  }

  Future<void> _pause() async {
    final paused = !_paused;
    final done = await guarded(context, 'pause or resume $_name', () async {
      await actions.pauseDevice!(device.nodeId, paused);
      return true;
    });
    if (!done || !mounted) return;
    setState(() => _paused = paused);
    showSnack(context, paused ? 'Paused $_name' : 'Resumed $_name');
    await _reload();
  }

  Future<void> _remove() async {
    final sure = await confirmRemoveDevice(context, _name, [
      for (final link in device.links)
        if (link.kind == DeviceLinkKind.sync) link.vaultName,
    ]);
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    final done = await guarded(context, 'remove $_name', () async {
      await actions.remove!(device.nodeId);
      return true;
    });
    if (!mounted) return;
    if (!done) return setState(() => _busy = false);
    showSnack(context, 'Removed $_name');
    Navigator.of(context).pop();
  }

  Future<void> _give() async {
    final add = widget.onAdd;
    // The Add page offers only devices of one's own.
    if (add == null || device.owner != null) {
      return giveVaultTo(
        context,
        data: data,
        targets: [device],
        title: 'Give a box to $_name',
        everyone: '$_name has it',
        give: actions.giveVault!,
      );
    }
    final id = await pickBoxFor(context, data, device, name: _name);
    if (id == null || !mounted) return;
    await add(id);
    if (mounted) await widget.onChanged?.call();
  }

  static String linkState(DeviceLink link) {
    switch (link.kind) {
      case DeviceLinkKind.shareTo:
        return link.shares.length == 1
            ? 'Gets 1 share from this box'
            : 'Gets ${link.shares.length} shares from this box';
      case DeviceLinkKind.shareFrom:
        return 'Sends you this shared box';
      case DeviceLinkKind.sync:
        return link.error != null
            ? 'Last try failed: ${link.error}'
            : link.pending > 0
            ? changesWaiting(link.pending)
            : link.syncedAt == null
            ? linksState([link])
            : '${linksState([link])}${routeSuffix(link.route)}';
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
    final waiting = [
      for (final file in actions.waiting?.call() ?? const <SyncWaitingFile>[])
        if (file.nodeId == device.nodeId) file,
    ];
    final lastSeen = device.lastSeen;
    final lastRoute = device.links
        .where((link) => lastSeen != null && link.lastSyncAt == lastSeen)
        .map((link) => link.route)
        .nonNulls
        .firstOrNull;
    final pairedAt = device.pairedAt;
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
            title: 'Boxes',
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
                  title: 'Give a box',
                  subtitle: 'It asks to accept, then syncs',
                  enabled: !_busy && !_paused,
                  onTap: () => unawaited(_give()),
                ),
            ],
          ),
          if (waiting.isNotEmpty || actions.openActivity != null)
            AppSection(
              title: 'Files',
              children: [
                if (waiting.isNotEmpty)
                  AppTile(
                    icon: Icons.schedule,
                    title: changesWaiting(waiting.length),
                    subtitle: 'Shows the files',
                    chevron: true,
                    onTap: () =>
                        unawaited(_openWaiting(context, data, waiting)),
                  ),
                if (actions.openActivity != null)
                  AppTile(
                    icon: Icons.history,
                    title: 'Activity',
                    subtitle: 'Files sent and received',
                    chevron: true,
                    onTap: () =>
                        unawaited(actions.openActivity!(nodeId: device.nodeId)),
                  ),
              ],
            ),
          AppSection(
            title: 'Device',
            children: [
              if (actions.syncNow != null && syncs)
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
                      ? 'Syncs again in every box'
                      : 'Stops syncing in every box until you resume',
                  enabled: !_busy,
                  onTap: () => unawaited(_pause()),
                ),
              if (actions.remove != null && syncs)
                AppTile(
                  icon: AppIcons.delete,
                  title: 'Remove device',
                  subtitle: 'Unpairs it from every box',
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
          AppSection(
            title: 'Details',
            children: [
              AppTile(
                icon: Icons.fingerprint,
                title: 'ID',
                subtitle: device.nodeId,
                trailing: IconButton(
                  tooltip: 'Copy ID',
                  icon: const Icon(Icons.copy),
                  onPressed: () => unawaited(_copyId()),
                ),
              ),
              AppTile(
                icon: AppIcons.syncManaged,
                title: 'Connection now',
                subtitle: _paused ? 'Paused' : _routeWords(widget.route),
              ),
              if (lastRoute != null)
                AppTile(
                  icon: AppIcons.sync,
                  title: 'Connection at the last sync',
                  subtitle: _routeWords(lastRoute),
                ),
              BluetoothSpeedTiles(
                bluetooth: actions.bluetooth,
                nodeId: device.nodeId,
              ),
              AppTile(
                icon: Icons.visibility_outlined,
                title: 'Last seen',
                subtitle: lastSeen == null
                    ? 'Not synced yet'
                    : deviceSinceLabel(lastSeen),
              ),
              if (pairedAt != null)
                AppTile(
                  icon: AppIcons.link,
                  title: 'Paired since',
                  subtitle: deviceSinceLabel(pairedAt),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// Frame: sync_vault_page
/// One vault, opened from its dashboard card: its devices and Add device, what
/// waits for them, its size, Sync now, history, older versions, its folder,
/// the files skipped for their names and Pause.
class SyncVaultPage extends StatefulWidget {
  const SyncVaultPage({
    super.key,
    required this.vault,
    required this.data,
    required this.actions,
    required this.knownTags,
    this.online = const {},
    this.activity,
    this.latest,
    this.onChanged,
    this.showDevices = true,
  });

  /// False where the page it was opened from lists the devices itself.
  final bool showDevices;
  final OverviewVault vault;
  final SyncOverview data;
  final SyncActions actions;
  final List<String> knownTags;
  final Map<String, String> online;
  final ValueListenable<SyncActivityState>? activity;

  /// Newer data than [data], as the page behind this one loads it.
  final ValueListenable<SyncOverview?>? latest;

  /// Loads [latest] again after a page opened from here may have changed it.
  final Future<void> Function()? onChanged;

  @override
  State<SyncVaultPage> createState() => _SyncVaultPageState();
}

class _SyncVaultPageState extends State<SyncVaultPage> {
  late bool _paused = widget.vault.paused;
  SyncRecordSize? _size;
  bool _busy = false;

  SyncOverview get data => widget.latest?.value ?? widget.data;

  OverviewVault get vault =>
      data.vaults.where((vault) => vault.id == widget.vault.id).firstOrNull ??
      widget.vault;

  @override
  void initState() {
    super.initState();
    widget.activity?.addListener(_refresh);
    widget.latest?.addListener(_refresh);
    unawaited(_loadSize());
  }

  @override
  void dispose() {
    widget.activity?.removeListener(_refresh);
    widget.latest?.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _loadSize() async {
    final SyncRecordSize? size;
    try {
      size = await widget.actions.vaultSize?.call(vault.id);
    } catch (_) {
      return;
    }
    if (mounted && size != null) setState(() => _size = size);
  }

  static String _sizeLine(SyncRecordSize size) {
    final count = NumberFormat.decimalPattern('en_US').format(size.files);
    final bytes = size.bytes;
    return [
      size.files == 1 ? '1 file' : '$count files',
      if (bytes != null) sizeInWords(bytes),
    ].join(' · ');
  }

  Future<void> _syncNow() async {
    setState(() => _busy = true);
    await guarded(context, 'sync ${vault.name}', () async {
      final why = await widget.actions.syncVault!(vault.id);
      if (mounted) {
        showSnack(context, why ?? 'Sync of ${vault.name} finished');
      }
      return true;
    });
    if (!mounted) return;
    setState(() => _busy = false);
    unawaited(_loadSize());
  }

  Future<void> _pause() async {
    final paused = !_paused;
    final done = await guarded(
      context,
      'pause or resume ${vault.name}',
      () async {
        await widget.actions.pauseVault!(vault.id, paused);
        return true;
      },
    );
    if (!done || !mounted) return;
    setState(() => _paused = paused);
    showSnack(
      context,
      paused ? 'Paused ${vault.name}' : 'Resumed ${vault.name}',
    );
  }

  Future<void> _openDevice(OverviewDevice device) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SyncDevicePage(
          device: device,
          data: data,
          actions: widget.actions,
          route: widget.online[device.nodeId],
          knownTags: widget.knownTags,
          latest: widget.latest,
          onChanged: widget.onChanged,
          activity: widget.activity,
        ),
      ),
    );
    if (mounted) await widget.onChanged?.call();
  }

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
      for (final device in data.devices)
        for (final link in device.links)
          if (link.vaultId == vault.id) (device, link),
    ];
    final actions = widget.actions;
    final canAdd = actions.addDevice != null && vault.active;
    final size = _size;
    final skipped = actions.skippedNames?.call(vault.id) ?? const <String>[];
    final waiting = [
      for (final file in actions.waiting?.call() ?? const <SyncWaitingFile>[])
        if (file.vaultId == vault.id) file,
    ];
    final waitingFor = [
      for (final (device, _) in devices)
        (
          device,
          [
            for (final file in waiting)
              if (file.nodeId == device.nodeId) file,
          ],
        ),
    ].where((entry) => entry.$2.isNotEmpty).toList();
    final canSync =
        actions.syncVault != null &&
        devices.any((entry) => entry.$2.kind == DeviceLinkKind.sync);
    final vaultTiles = [
      if (size != null)
        AppTile(
          icon: AppIcons.folder,
          title: 'Files',
          subtitle: _sizeLine(size),
        ),
      if (canSync)
        AppTile(
          icon: AppIcons.syncBusy,
          title: 'Sync now',
          enabled: !_busy && !_paused,
          onTap: () => unawaited(_syncNow()),
        ),
      if (actions.openActivity != null)
        AppTile(
          icon: Icons.history,
          title: 'Activity',
          subtitle: 'Files sent and received',
          chevron: true,
          onTap: () => unawaited(actions.openActivity!(vaultId: vault.id)),
        ),
      if (actions.openVersions != null)
        AppTile(
          icon: Icons.restore,
          title: 'Older versions',
          subtitle: 'Copies kept before sync replaced a file',
          chevron: true,
          onTap: () => unawaited(actions.openVersions!(vault.id)),
        ),
      if (actions.openFolder != null)
        AppTile(
          icon: AppIcons.folderOpen,
          title: 'Open folder',
          onTap: () => unawaited(actions.openFolder!(vault.id)),
        ),
      if (skipped.isNotEmpty)
        AppTile(
          icon: Icons.drive_file_rename_outline,
          title: skipped.length == 1
              ? '1 file skipped for its name'
              : '${skipped.length} files skipped for their names',
          subtitle: 'This device cannot keep them',
          chevron: true,
          onTap: () => unawaited(
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SyncSkippedPage(paths: skipped),
              ),
            ),
          ),
        ),
      if (actions.pauseVault != null && vault.sharedFrom == null)
        AppTile(
          icon: _paused ? AppIcons.sync : AppIcons.syncPaused,
          title: _paused ? 'Resume syncing' : 'Pause syncing',
          subtitle: _paused
              ? 'Syncs again with its devices'
              : 'Stops syncing with every device until you resume',
          onTap: () => unawaited(_pause()),
        ),
    ];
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
              vaultStatus(shown, data, activity),
              style: theme.textTheme.bodyLarge?.copyWith(
                color: toneColor(vaultTone(shown, activity), theme.colorScheme),
              ),
            ),
          ),
          if (widget.showDevices)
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
                if (actions.addDevice != null)
                  AppTile(
                    icon: Icons.add,
                    title: 'Add device',
                    subtitle: canAdd
                        ? 'Show or scan a pairing code'
                        : 'Open ${vault.name} first, or give it from a '
                              "device's page",
                    enabled: canAdd,
                    onTap: () => unawaited(actions.addDevice!()),
                  ),
              ],
            ),
          if (waitingFor.isNotEmpty)
            AppSection(
              title: 'Waiting',
              children: [
                for (final (device, files) in waitingFor)
                  AppTile(
                    icon: Icons.schedule,
                    title: 'For ${device.name}',
                    subtitle: changesWaiting(files.length),
                    chevron: true,
                    onTap: () => unawaited(_openWaiting(context, data, files)),
                  ),
              ],
            ),
          if (vaultTiles.isNotEmpty)
            AppSection(title: 'Box', children: vaultTiles),
        ],
      ),
    );
  }
}

// Frame: sync_rename_dialog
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
