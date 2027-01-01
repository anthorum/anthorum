// Feature: p2p
// Surface: settingsSync
import 'dart:async';

import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:material_ui/material_ui.dart';

import '../../sync_when.dart';

// Frame: sync_when_sheet
/// How often sync runs by itself: on Android for Wi-Fi, mobile data and
/// roaming each, elsewhere one choice.
class SyncWhenSheet extends StatelessWidget {
  const SyncWhenSheet({super.key, required this.when});

  final SyncWhen when;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: when,
    builder: (context, _) => AppSheet(
      title: 'When to sync',
      subtitle: 'This device, all boxes. Sync now always works.',
      children: [
        for (final net
            in SyncWhen.knowsNet ? SyncNet.values : const [SyncNet.wifi])
          ListTile(
            title: Text(SyncWhen.knowsNet ? net.label : 'Sync'),
            subtitle: net == SyncNet.mobile
                ? const Text("Also another phone's hotspot")
                : null,
            trailing: DropdownButton<SyncPace>(
              key: ValueKey('sync-when-${net.name}'),
              value: when.paceOf(net),
              items: [
                for (final pace in SyncPace.values)
                  DropdownMenuItem(value: pace, child: Text(pace.label)),
              ],
              onChanged: (pace) {
                if (pace == null) return;
                unawaited(
                  guarded(context, 'change when to sync', () async {
                    await when.choose(net, pace);
                    return true;
                  }),
                );
              },
            ),
          ),
      ],
    ),
  );
}
