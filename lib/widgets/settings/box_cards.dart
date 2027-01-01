// Feature: vaults
/// The cards of the Boxes and devices screen: one per box, one per device,
/// and the words for their state.
library;

import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/constants.dart';

import '../../p2p/sync_overview.dart';
import '../../sync_notices.dart';
import 'sync_parts.dart';

/// What this device is called in a sentence.
String thisDeviceWord(BuildContext context) =>
    switch (Theme.of(context).platform) {
      TargetPlatform.android || TargetPlatform.iOS => 'phone',
      _ => 'computer',
    };

bool _connected(String? route) =>
    !const {null, 'offline', 'refused'}.contains(route);

/// When a device was last in contact, as its rows say it.
String deviceSeen(OverviewDevice device, String? route) {
  if (device.paused) return 'paused';
  if (route == 'refused') return 'does not let this device in';
  if (_connected(route)) return 'connected now';
  final seen = device.lastSeen;
  return seen == null ? 'not synced yet' : 'last seen ${syncAgo(seen)}';
}

String pagesWait(int count) =>
    count == 1 ? '1 page waits' : '$count pages wait';

/// A box's one line of state.
String boxState(
  OverviewVault vault,
  SyncOverview data,
  SyncActivityState? activity, {
  required String word,
}) {
  final keeper = vault.keeper;
  if (keeper != null) {
    final may = vault.comments ? 'can comment' : 'can only read it';
    return keeper.isEmpty ? 'You $may' : 'From $keeper · you $may';
  }
  if (vault.paused) return 'Paused';
  final running = activity?.running[vault.name];
  if (running != null) return running;
  final failed = activity?.failed[vault.name];
  if (failed != null) return 'Last try failed: $failed';
  if (vault.onlyHere) {
    return vault.people.isEmpty
        ? 'Only on this $word · no copy'
        : 'Only on this $word · changes go as a file';
  }
  final waiting = data.filesWaiting(vault.id);
  if (waiting > 0) {
    final late = [
      for (final device in data.devices)
        if (!device.paused &&
            device.links.any(
              (link) => link.vaultId == vault.id && link.pending > 0,
            ))
          device.name,
    ];
    final whom = late.length == 1 ? late.single : '${late.length} devices';
    return '${pagesWait(waiting)} for $whom';
  }
  if (vault.syncDevices.isEmpty &&
      vault.sharedFrom == null &&
      !vault.cloud &&
      vault.shareDevices.isNotEmpty) {
    return 'Only on this $word · sends some pages';
  }
  final silent = data.unconfirmed(vault.id);
  if (silent.isNotEmpty) return notConfirmedBy(silent);
  return switch (data.lastSyncOf(vault.id)) {
    final at? when vault.deviceIds.isEmpty =>
      'Saved to Nextcloud ${syncAgo(at)}',
    final at? when !data.counted => 'Last synced ${syncAgo(at)}',
    final at? => 'Same everywhere · ${syncAgo(at)}',
    null when vault.cloud && vault.deviceIds.isEmpty => 'On Nextcloud',
    null => 'Not synced yet',
  };
}

/// A card: its header, its groups of rows and at most one add row.
class DashCard extends StatelessWidget {
  const DashCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    ),
  );
}

/// The name of a group of rows inside a card.
class _Group extends StatelessWidget {
  const _Group(this.name);

  final String name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(kSpace16, kSpace8, kSpace16, 0),
      child: Text(
        name,
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// One box: its state, the devices it is on and the people it is with.
class BoxCard extends StatelessWidget {
  const BoxCard({
    super.key,
    required this.vault,
    required this.data,
    required this.online,
    required this.onOpen,
    this.onAdd,
    this.onPerson,
    this.activity,
  });

  final OverviewVault vault;
  final SyncOverview data;

  /// Reachability per node id.
  final Map<String, String> online;
  final SyncActivityState? activity;

  /// Opens the box's page, from the header.
  final VoidCallback onOpen;

  /// Opens the box's Add page; without one the add row opens its page.
  final VoidCallback? onAdd;

  /// Opens the sheet of one person, by their place on the box's list.
  final ValueChanged<String>? onPerson;

  String _onDevice(OverviewDevice device, DeviceLink link) => [
    deviceSeen(device, online[device.nodeId]),
    if (link.kind == DeviceLinkKind.shareTo) 'gets some pages',
    if (link.kind == DeviceLinkKind.shareFrom) 'keeps it',
    if (link.pending > 0) pagesWait(link.pending),
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final word = thisDeviceWord(context);
    final keeper = vault.keeper;
    final cloudAt = data.cloudSyncAt[vault.id];
    final shared = vault.people.isNotEmpty || keeper != null;
    return DashCard(
      children: [
        AppTile(
          flat: true,
          icon: shared ? Icons.folder_shared_outlined : AppIcons.folder,
          title: vault.name,
          subtitle: boxState(vault, data, activity, word: word),
          chevron: true,
          onTap: onOpen,
        ),
        const _Group('On devices'),
        AppTile(
          flat: true,
          icon: word == 'phone'
              ? Icons.smartphone_outlined
              : Icons.computer_outlined,
          title: 'This $word',
          subtitle: 'here',
        ),
        for (final device in data.devices)
          if (device.links.where((link) => link.vaultId == vault.id).firstOrNull
              case final link?)
            AppTile(
              flat: true,
              icon: AppIcons.syncManaged,
              title: device.name,
              subtitle: _onDevice(device, link),
            ),
        if (vault.cloud)
          AppTile(
            flat: true,
            icon: Icons.cloud_outlined,
            title: 'Nextcloud',
            subtitle: cloudAt == null
                ? 'a copy on a server'
                : 'synced ${syncAgo(cloudAt)}',
          ),
        const _Group('With people'),
        if (keeper != null &&
            keeper.isNotEmpty &&
            !vault.people.any((person) => person.name == keeper))
          AppTile(
            flat: true,
            icon: Icons.person_outline,
            title: keeper,
            subtitle: 'keeps it',
          ),
        for (final person in vault.people)
          AppTile(
            flat: true,
            icon: Icons.person_outline,
            title: person.name,
            subtitle: [
              if (person.name == keeper)
                'keeps it'
              else if (person.owner)
                'owner'
              else if (person.comments)
                'can comment'
              else if (person.reads)
                'reads'
              else
                'can edit',
              if (person.lastSeen case final at?)
                'last seen ${syncAgo(at)}'
              else
                'not seen yet',
            ].join(' · '),
            onTap: onPerson == null ? null : () => onPerson!(person.id),
          ),
        if (vault.people.isEmpty && keeper == null)
          const AppTile(
            flat: true,
            icon: Icons.person_outline,
            title: 'Only you',
          ),
        // Surface: moreShare
        AppTile(
          flat: true,
          icon: Icons.add,
          title: keeper == null
              ? 'Add a device or a person'
              : 'Add a device of mine',
          onTap: onAdd ?? onOpen,
        ),
      ],
    );
  }
}

/// One paired device: whose it is, when it was seen, its boxes and the boxes
/// of mine it does not have.
class DeviceCard extends StatelessWidget {
  const DeviceCard({
    super.key,
    required this.device,
    required this.data,
    required this.onOpen,
    this.route,
    this.twin = false,
    this.onGive,
  });

  final OverviewDevice device;
  final SyncOverview data;
  final String? route;

  /// Another device has the same name: the start of the ID tells them apart.
  final bool twin;
  final VoidCallback onOpen;

  /// Offers it a box; null hides the row.
  final VoidCallback? onGive;

  String _box(DeviceLink link) {
    final error = link.error;
    if (error != null) return 'Last try failed: $error';
    if (link.pending > 0) return pagesWait(link.pending);
    return switch (link.kind) {
      DeviceLinkKind.shareTo => 'Gets some pages',
      DeviceLinkKind.shareFrom => 'You can only read it',
      DeviceLinkKind.sync => linksState([link]),
    };
  }

  /// The boxes of mine that the device does not have.
  static List<OverviewVault> without(
    OverviewDevice device,
    SyncOverview data,
  ) => [
    for (final vault in data.vaults)
      if (vault.keeper == null &&
          !device.links.any((link) => link.vaultId == vault.id))
        vault,
  ];

  @override
  Widget build(BuildContext context) {
    final missing = without(device, data);
    return DashCard(
      children: [
        AppTile(
          flat: true,
          icon: AppIcons.syncManaged,
          title: device.name,
          subtitle: [
            device.owner ?? 'Yours',
            deviceSeen(device, route),
            if (twin) 'ID ${shortDeviceId(device.nodeId)}',
            for (final tag in device.tags) '#$tag',
          ].join(' · '),
          chevron: true,
          onTap: onOpen,
        ),
        for (final link in device.links)
          AppTile(
            flat: true,
            icon: AppIcons.folder,
            title: link.vaultName,
            subtitle: _box(link),
          ),
        for (final vault in missing)
          AppTile(
            flat: true,
            icon: Icons.folder_off_outlined,
            title: vault.name,
            subtitle: 'Not on it',
          ),
        if (onGive != null && missing.isNotEmpty)
          // Surface: settingsSync
          AppTile(
            flat: true,
            icon: Icons.add,
            title: 'Give it a box',
            onTap: onGive,
          ),
      ],
    );
  }
}

/// A card with rows of boxes: this device, or Nextcloud.
class PlaceCard extends StatelessWidget {
  const PlaceCard({
    super.key,
    required this.icon,
    required this.title,
    required this.detail,
    required this.boxes,
    this.onAdd,
    this.addLabel = '',
  });

  final IconData icon;
  final String title;
  final String detail;

  /// Name and state of each box.
  final List<(String, String)> boxes;
  final VoidCallback? onAdd;
  final String addLabel;

  @override
  Widget build(BuildContext context) => DashCard(
    children: [
      AppTile(flat: true, icon: icon, title: title, subtitle: detail),
      for (final (name, state) in boxes)
        AppTile(
          flat: true,
          icon: AppIcons.folder,
          title: name,
          subtitle: state,
        ),
      if (onAdd != null)
        AppTile(flat: true, icon: Icons.add, title: addLabel, onTap: onAdd),
    ],
  );
}
