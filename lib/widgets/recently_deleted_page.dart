/// Settings > Sync > Recently deleted: what was deleted in the last 30 days,
/// each with Put back: vaults (vault_bin.dart), and the trips, projects and
/// books of the open one (thing_bin.dart).
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/load_view.dart';
import 'package:anthorum_ui/ds/snack.dart';

import '../thing_bin.dart';
import '../thing_delete.dart' show RemovedThing;
import '../vault.dart';
import '../vault_bin.dart';
import '../vault_registry.dart';
import '../workspace_controller.dart';
import 'settings/settings_page.dart';

/// How many can be put back. What has had its 30 days is removed first.
Future<int> recentlyDeletedCount(VaultRegistry registry, Vault? open) async {
  final bin = VaultBin.of(registry);
  await bin.purge(registry);
  return (await bin.list()).length + (await _things(open)).length;
}

Future<List<KeptThing>> _things(Vault? open) async {
  if (open == null) return const [];
  await pruneThings(open.storage);
  return keptThings(open.storage);
}

Future<void> showRecentlyDeleted(
  BuildContext context,
  VaultRegistry registry,
  WorkspaceController workspace,
) => Navigator.of(context).push<void>(
  MaterialPageRoute<void>(
    builder: (_) => RecentlyDeletedPage(
      registry: registry,
      open: workspace.vault,
      onThingBack: (paths) => showThingBack(workspace, paths),
    ),
  ),
);

/// The [paths] of a deleted thing were written back.
Future<void> showThingBack(
  WorkspaceController workspace,
  Iterable<String> paths,
) async {
  // The open page takes the text, or its next save would write the old one.
  if (workspace.note case final open? when paths.contains(open)) {
    await workspace.applyRestored(open);
  }
  await workspace.refreshIndex(updateStatus: false, always: true);
  workspace.queueCloudSync();
}

typedef _Row = ({
  IconData icon,
  String name,
  int days,
  DateTime at,
  Future<void> Function() putBack,
});

// Surface: settingsSync
// Frame: recently_deleted
class RecentlyDeletedPage extends StatefulWidget {
  const RecentlyDeletedPage({
    super.key,
    required this.registry,
    this.open,
    this.onThingBack,
    this.bin,
    this.now,
  });

  final VaultRegistry registry;

  /// The open vault, whose deleted trips, projects and books are listed.
  final Vault? open;
  final Future<void> Function(Iterable<String> paths)? onThingBack;

  /// Null for the bin of [registry].
  final VaultBin? bin;
  final DateTime? now;

  @override
  State<RecentlyDeletedPage> createState() => _RecentlyDeletedPageState();
}

class _RecentlyDeletedPageState extends State<RecentlyDeletedPage> {
  late final VaultBin _bin = widget.bin ?? VaultBin.of(widget.registry);
  var _revision = 0;
  var _busy = false;

  Future<List<_Row>> _load() async {
    await _bin.purge(widget.registry);
    final now = widget.now ?? DateTime.now();
    return [
      for (final item in await _bin.list())
        (
          icon: AppIcons.folder,
          name: item.name,
          days: item.daysLeft(now),
          at: item.deletedAt,
          putBack: () => _bin.putBack(widget.registry, item),
        ),
      for (final thing in await _things(widget.open))
        (
          icon: AppIcons.library,
          name: thing.title,
          days: thing.daysLeft(now),
          at: thing.deletedAt,
          putBack: () => _thingBack(thing),
        ),
    ]..sort((a, b) => b.at.compareTo(a.at));
  }

  Future<void> _thingBack(KeptThing thing) async {
    final left = await RemovedThing(widget.open!, thing).restore();
    await widget.onThingBack?.call(thing.files.keys);
    if (left.isEmpty) return;
    throw StateError(
      '${left.length} of its files could not be put back: there is a newer '
      'file in the place, or no room. The rest is back.',
    );
  }

  Future<void> _putBack(_Row item) async {
    // A second tap would find the folder that the first one put back.
    if (_busy) return;
    _busy = true;
    final done = await guarded(context, 'put ${item.name} back', () async {
      await item.putBack();
      return true;
    });
    _busy = false;
    if (!mounted) return;
    setState(() => _revision++);
    if (done) showSnack(context, '“${item.name}” is back');
  }

  @override
  Widget build(BuildContext context) => SettingsPage(
    title: 'Recently deleted',
    asList: true,
    children: [
      LoadView<List<_Row>>(
        load: _load,
        doing: 'read what was deleted',
        reloadOn: _revision,
        builder: (context, items) {
          if (items.isEmpty) {
            return const AppEmptyState(
              icon: AppIcons.folder,
              title: 'Nothing deleted lately',
              hint: 'What you delete stays here for $deletedKeptDays days.',
            );
          }
          return Column(
            children: [
              for (final item in items)
                ListTile(
                  leading: Icon(item.icon),
                  title: Text(item.name),
                  subtitle: Text(switch (item.days) {
                    1 => 'Removed for good in 1 day',
                    final days => 'Removed for good in $days days',
                  }),
                  trailing: TextButton(
                    onPressed: () => unawaited(_putBack(item)),
                    child: const Text('Put back'),
                  ),
                ),
            ],
          );
        },
      ),
    ],
  );
}
