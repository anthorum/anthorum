// Surface: settingsSync
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_core/anthorum_core.dart' show sizeInWords;
import '../../p2p/peer_entry.dart';
import '../../p2p/sync_attention.dart';
import '../../p2p/sync_overview.dart';
import '../../sync_notices.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/load_view.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'bluetooth_tiles.dart';
import 'box_cards.dart';
import 'sync_detail_pages.dart';
import 'sync_parts.dart';
import 'sync_when_sheet.dart';

export '../../p2p/sync_record.dart' show SyncRecordSize;
export 'box_cards.dart';
export 'sync_detail_pages.dart';
export 'sync_parts.dart';
export 'sync_waiting_page.dart';

/// Width from which the dashboard shows boxes and devices side by side.
const syncDashboardWideWidth = 840.0;

// Frame: sync_overview_page, sync_overview_tag, sync_overview_vaults
// Frame: sync_overview_wide, sync_overview_needs
/// Boxes and devices: one screen with a card per box (its devices and people)
/// and a card per device (its boxes). Phones switch between the two views,
/// wide screens show them side by side. The list of boxes opens it on the
/// boxes, Settings > Devices on the devices. The activity card on top says
/// what syncs now, then what needs the person.
class SyncOverviewPage extends StatefulWidget {
  const SyncOverviewPage({
    super.key,
    required this.load,
    required this.actions,
    this.boxes = false,
    this.activity,
    this.thisDevice,
    this.attention,
    this.onVault,
    this.onAdd,
    this.onPerson,
  });

  /// Starts on the Boxes view.
  final bool boxes;

  /// Opens the page of a box card; null opens its files and sync page.
  final Future<void> Function(String vaultId)? onVault;

  /// Opens the Add page of a box, from its card and from Give it a box; null
  /// opens the box's page, and Give it a box offers the picked box at once.
  final Future<void> Function(String vaultId)? onAdd;

  /// Opens the sheet of one person on a box card.
  final Future<void> Function(String vaultId, String personId)? onPerson;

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
  late var _showBoxes = widget.boxes;

  /// Reachability per node id, filled in as the probes answer.
  final _online = <String, String>{};

  /// Bytes per box id, as far as they are known.
  final _bytes = <String, int>{};
  var _sized = false;

  SyncActions get _actions => widget.actions;

  var _showAll = false;
  var _loads = 0;
  var _running = <String>{};
  Future<void>? _first;
  Timer? _recheck;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _running = {...?widget.activity?.value.running.keys};
    widget.activity?.addListener(_changed);
    _actions.when?.addListener(_waitChanged);
    _recheck = Timer.periodic(
      const Duration(seconds: 60),
      (_) => unawaited(_reload(probe: true)),
    );
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(_reload(probe: true)),
    );
    _first = _reload(probe: true);
  }

  @override
  void dispose() {
    widget.activity?.removeListener(_changed);
    _actions.when?.removeListener(_waitChanged);
    _recheck?.cancel();
    _lifecycle.dispose();
    _latest.dispose();
    super.dispose();
  }

  void _waitChanged() {
    if (mounted) setState(() {});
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
      unawaited(_size(data));
    } else if (!probe) {
      return;
    }
    if (probe) unawaited(_actions.bluetooth.refresh());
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

  /// Once: how big each box is, for the card of this device.
  Future<void> _size(SyncOverview data) async {
    final size = _actions.vaultSize;
    if (_sized || size == null) return;
    _sized = true;
    for (final vault in data.vaults) {
      try {
        final bytes = (await size(vault.id))?.bytes;
        if (!mounted) return;
        if (bytes != null) setState(() => _bytes[vault.id] = bytes);
      } catch (error, stack) {
        unawaited(AppLog.instance?.record('size a box', error, stack));
      }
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
          latest: _latest,
          onChanged: _reload,
          onAdd: widget.onAdd,
        ),
      ),
    );
    await _reload();
  }

  Future<void> _openVault(OverviewVault vault) async {
    if (widget.onVault case final open?) {
      await open(vault.id);
      if (mounted) await _reload();
      return;
    }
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
    await guarded(context, 'add a device', () async {
      await _actions.addDevice!();
      return true;
    });
    if (mounted) await _reload(probe: true);
  }

  Future<void> _give(
    SyncOverview data,
    List<OverviewDevice> targets, {
    required String title,
    required String everyone,
  }) async {
    await giveVaultTo(
      context,
      data: data,
      targets: targets,
      title: title,
      everyone: everyone,
      give: _actions.giveVault!,
    );
    await _reload();
  }

  Future<void> _addTo(String vaultId) async {
    await widget.onAdd!(vaultId);
    if (mounted) await _reload();
  }

  Future<void> _showPerson(String vaultId, String personId) async {
    await widget.onPerson!(vaultId, personId);
    if (mounted) await _reload();
  }

  /// Picks a box for [device], then opens its Add page.
  Future<void> _pickBox(SyncOverview data, OverviewDevice device) async {
    final id = await pickBoxFor(context, data, device);
    if (id != null && mounted) await _addTo(id);
  }

  Future<void> _backUp(List<OverviewVault> boxes) async {
    final id = await showAppSheet<String>(
      context,
      isScrollControlled: true,
      builder: (_) => BackUpBoxSheet(boxes: boxes),
    );
    if (id == null || !mounted) return;
    await _openVault(boxes.firstWhere((vault) => vault.id == id));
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
      // Answered on the other device: there is nothing to open here.
      case SyncAttentionKind.bigSync when item.nodeId != null:
      case SyncAttentionKind.conflicts when item.nodeId != null:
        return null;
      case SyncAttentionKind.bigSync when !(vault?.active ?? false):
        return vault == null ? null : () => unawaited(_openVault(vault));
      case SyncAttentionKind.bigSync:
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
    var works = true;
    final answered = await guarded(
      context,
      accept ? 'add ${offer.vaultName}' : 'decline ${offer.vaultName}',
      () async {
        works = await _actions.answerOffer!(offer, accept);
        return true;
      },
    );
    if (!mounted || !answered) return;
    showSnack(
      context,
      !works
          ? 'This offer no longer works. Offer ${offer.vaultName} again on '
                '${offer.fromName}.'
          : accept
          ? '${offer.vaultName} added. It syncs with ${offer.fromName} now.'
          : 'Declined ${offer.vaultName}',
    );
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final wide = MediaQuery.sizeOf(context).width >= syncDashboardWideWidth;
    final appBar = AppBar(
      title: Text(
        wide
            ? 'Boxes and devices'
            : _showBoxes
            ? 'Boxes'
            : 'Devices',
      ),
      actions: [
        if (_actions.openActivity != null)
          IconButton(
            tooltip: 'Activity',
            icon: const Icon(Icons.history),
            onPressed: () => unawaited(_openActivity()),
          ),
      ],
    );
    if (data == null) {
      return Scaffold(
        appBar: appBar,
        body: LoadView<void>(
          doing: 'show your boxes',
          load: () {
            final first = _first ?? _reload(probe: true);
            _first = null;
            return first;
          },
          builder: (_, _) => const SizedBox.shrink(),
        ),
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
    final needs = [
      for (final item
          in widget.attention?.call(data) ??
              syncAttention(data, now: DateTime.now().toUtc()))
        if (item.kind != SyncAttentionKind.offer ||
            _actions.answerOffer != null)
          item,
    ];
    final boxCards = <Widget>[
      for (final vault in vaults)
        BoxCard(
          vault: vault,
          data: data,
          online: _online,
          activity: activity,
          onOpen: () => unawaited(_openVault(vault)),
          onAdd: widget.onAdd == null
              ? null
              : () => unawaited(_addTo(vault.id)),
          onPerson: widget.onPerson == null
              ? null
              : (person) => unawaited(_showPerson(vault.id, person)),
        ),
    ];
    final deviceCards = _deviceCards(data, devices, activity);
    return Scaffold(
      appBar: appBar,
      body: ListView(
        padding: const EdgeInsets.all(kSpace16),
        children: [
          SyncActivityCard(
            headline: syncHeadline(
              data,
              activity,
              needsYou: needs.length,
              waits: _actions.when?.waits,
            ),
            showFailures: !needs.any(
              (item) => item.kind == SyncAttentionKind.failed,
            ),
            activity: activity,
            thisDevice: widget.thisDevice,
            devices: data.devices.length,
            online: _actions.probe == null
                ? null
                : data.devices
                      .where(
                        (device) => switch (_online[device.nodeId]) {
                          null || 'offline' || 'refused' => false,
                          _ => true,
                        },
                      )
                      .length,
          ),
          if (needs.isNotEmpty) ...[
            const SizedBox(height: kSpace8),
            Column(
              children: [
                for (final item in _showAll ? needs : needs.take(3))
                  AppTile(
                    icon: attentionIcon(item.kind),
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
                    onPressed: () => unawaited(
                      _give(
                        data,
                        devices,
                        title: 'Give a box to $_tag',
                        everyone: 'Every $_tag device has it',
                      ),
                    ),
                    icon: const Icon(Icons.folder_shared_outlined),
                    label: Text(
                      'Give a box to $_tag',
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
                Expanded(child: _column('Boxes', vaults.length, boxCards)),
                Expanded(
                  child: _column('Devices', devices.length, deviceCards),
                ),
              ],
            )
          else ...[
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(
                  value: true,
                  icon: const Icon(AppIcons.folder),
                  label: Text('Boxes · ${vaults.length}'),
                ),
                ButtonSegment(
                  value: false,
                  icon: const Icon(AppIcons.syncManaged),
                  label: Text('Devices · ${devices.length}'),
                ),
              ],
              selected: {_showBoxes},
              showSelectedIcon: false,
              onSelectionChanged: (pick) =>
                  setState(() => _showBoxes = pick.single),
            ),
            const SizedBox(height: kSpace12),
            for (final card in _showBoxes ? boxCards : deviceCards)
              Padding(
                padding: const EdgeInsets.only(bottom: kSpace8),
                child: card,
              ),
          ],
          BluetoothSwitch(
            bluetooth: _actions.bluetooth,
            names: {for (final d in data.devices) d.nodeId: d.name},
          ),
          if (_actions.when case final times?)
            Padding(
              padding: const EdgeInsets.only(top: kSpace8),
              child: Card(
                margin: EdgeInsets.zero,
                child: AppTile(
                  icon: Icons.schedule,
                  title: 'When to sync',
                  subtitle: times.summary,
                  chevron: true,
                  onTap: () => unawaited(
                    showAppSheet<void>(
                      context,
                      isScrollControlled: true,
                      builder: (_) => SyncWhenSheet(when: times),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// This device first, the paired ones, Nextcloud, then "Add a device".
  /// A tag shows only the devices that have it.
  List<Widget> _deviceCards(
    SyncOverview data,
    List<OverviewDevice> devices,
    SyncActivityState? activity,
  ) {
    final word = thisDeviceWord(context);
    final names = <String, int>{};
    for (final device in data.devices) {
      names[device.name] = (names[device.name] ?? 0) + 1;
    }
    String count(int n) => n == 1 ? '1 box' : '$n boxes';
    final sized =
        data.vaults.isNotEmpty &&
        data.vaults.every((vault) => _bytes.containsKey(vault.id));
    final cloud = [
      for (final vault in data.vaults)
        if (vault.cloud) vault,
    ];
    final notBackedUp = [
      for (final vault in data.vaults)
        if (!vault.cloud && vault.keeper == null) vault,
    ];
    return [
      if (_tag == null)
        PlaceCard(
          icon: word == 'phone'
              ? Icons.smartphone_outlined
              : Icons.computer_outlined,
          title: 'This $word',
          detail: [
            count(data.vaults.length),
            if (sized) sizeInWords(_bytes.values.fold(0, (a, b) => a + b)),
          ].join(' · '),
          boxes: [
            for (final vault in data.vaults)
              (vault.name, boxState(vault, data, activity, word: word)),
          ],
        ),
      if (devices.isEmpty)
        const DashCard(
          children: [
            AppTile(
              flat: true,
              icon: AppIcons.syncManaged,
              title: 'No paired devices yet',
              subtitle: 'Add one to sync a box without a server',
            ),
          ],
        ),
      for (final device in devices)
        DeviceCard(
          device: device,
          data: data,
          route: _online[device.nodeId],
          twin: names[device.name]! > 1,
          onOpen: () => unawaited(_openDevice(device)),
          onGive:
              _actions.giveVault == null ||
                  device.paused ||
                  !device.links.any((link) => link.kind == DeviceLinkKind.sync)
              ? null
              // The Add page offers only devices of one's own.
              : widget.onAdd != null && device.owner == null
              ? () => unawaited(_pickBox(data, device))
              : () => unawaited(
                  _give(
                    data,
                    [device],
                    title: 'Give a box to ${device.name}',
                    everyone: '${device.name} has it',
                  ),
                ),
        ),
      if (_tag == null && cloud.isNotEmpty)
        PlaceCard(
          icon: Icons.cloud_outlined,
          title: 'Nextcloud',
          detail: count(cloud.length),
          boxes: [
            for (final vault in cloud)
              (
                vault.name,
                switch (data.cloudSyncAt[vault.id]) {
                  final at? => 'Synced ${syncAgo(at)}',
                  null => 'A copy on a server',
                },
              ),
          ],
          onAdd: notBackedUp.isEmpty
              ? null
              : () => unawaited(_backUp(notBackedUp)),
          addLabel: 'Back up another box',
        ),
      if (_actions.addDevice != null)
        DashCard(
          children: [
            AppTile(
              flat: true,
              icon: Icons.add,
              title: 'Add a device',
              onTap: () => unawaited(_add()),
            ),
          ],
        ),
    ];
  }

  /// A titled column of cards.
  Widget _column(String title, int count, List<Widget> cards) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: kSpace8,
    children: [
      Text('$title · $count', style: Theme.of(context).textTheme.titleMedium),
      ...cards,
    ],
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
    final devicesLine = online == null || devices == 0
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

// Frame: sync_backup_sheet
/// Picks the box to back up; its page is where that is turned on.
class BackUpBoxSheet extends StatelessWidget {
  const BackUpBoxSheet({super.key, required this.boxes});

  final List<OverviewVault> boxes;

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'Back up another box',
    subtitle: 'Opens the box, where you turn the backup on.',
    children: [
      for (final vault in boxes)
        AppTile(
          icon: AppIcons.folder,
          title: vault.name,
          chevron: true,
          onTap: () => Navigator.pop(context, vault.id),
        ),
    ],
  );
}
