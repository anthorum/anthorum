/// Settings > Sync > Recently deleted: what was deleted in the last 30 days,
/// each with Put back (vault_bin.dart).
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/load_view.dart';
import 'package:anthorum_ui/ds/snack.dart';

import '../vault_bin.dart';
import '../vault_registry.dart';
import 'settings/settings_page.dart';

/// How many can be put back. What has had its 30 days is removed first.
Future<int> recentlyDeletedCount(VaultRegistry registry) async {
  final bin = VaultBin.of(registry);
  await bin.purge(registry);
  return (await bin.list()).length;
}

Future<void> showRecentlyDeleted(
  BuildContext context,
  VaultRegistry registry,
) => Navigator.of(context).push<void>(
  MaterialPageRoute<void>(
    builder: (_) => RecentlyDeletedPage(registry: registry),
  ),
);

class RecentlyDeletedPage extends StatefulWidget {
  const RecentlyDeletedPage({
    super.key,
    required this.registry,
    this.bin,
    this.now,
  });

  final VaultRegistry registry;

  /// Null for the bin of [registry].
  final VaultBin? bin;
  final DateTime? now;

  @override
  State<RecentlyDeletedPage> createState() => _RecentlyDeletedPageState();
}

class _RecentlyDeletedPageState extends State<RecentlyDeletedPage> {
  late final VaultBin _bin = widget.bin ?? VaultBin.of(widget.registry);
  var _revision = 0;

  Future<List<DeletedVault>> _load() async {
    await _bin.purge(widget.registry);
    return _bin.list();
  }

  Future<void> _putBack(DeletedVault item) async {
    final done = await guarded(context, 'put ${item.name} back', () async {
      await _bin.putBack(widget.registry, item);
      return true;
    });
    if (!mounted) return;
    setState(() => _revision++);
    if (done) showSnack(context, '“${item.name}” is back');
  }

  @override
  Widget build(BuildContext context) => SettingsPage(
    title: 'Recently deleted',
    children: [
      LoadView<List<DeletedVault>>(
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
          final now = widget.now ?? DateTime.now();
          return Column(
            children: [
              for (final item in items)
                ListTile(
                  leading: const Icon(AppIcons.folder),
                  title: Text(item.name),
                  subtitle: Text(switch (item.daysLeft(now)) {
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
