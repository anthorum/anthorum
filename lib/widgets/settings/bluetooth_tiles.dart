// Feature: p2p
// Surface: settingsSync
import 'dart:async';

import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:material_ui/material_ui.dart';

import '../../p2p/bluetooth_sync.dart';
import 'sync_parts.dart';

/// "62 KB/s", "1.4 MB/s".
String speedLabel(int bytesPerSecond) => bytesPerSecond >= 1000 * 1000
    ? '${(bytesPerSecond / 1000 / 1000).toStringAsFixed(1)} MB/s'
    : '${(bytesPerSecond / 1000).ceil()} KB/s';

/// The switch for sync over Bluetooth under the list of devices, with what it
/// does now or what is still missing. Nothing on a phone that cannot do it.
class BluetoothSwitch extends StatelessWidget {
  const BluetoothSwitch({
    super.key,
    required this.bluetooth,
    required this.names,
  });

  final BluetoothSync bluetooth;

  /// Device names by node id.
  final Map<String, String> names;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: bluetooth,
    builder: (context, _) => !bluetooth.supported
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: kSpace8),
            child: Card(
              margin: EdgeInsets.zero,
              child: SwitchListTile(
                secondary: const Icon(Icons.bluetooth),
                title: const Text('Bluetooth'),
                subtitle: Text(bluetoothStatus(bluetooth, names)),
                value: bluetooth.chosen,
                onChanged: (on) => unawaited(
                  guarded(context, 'change Bluetooth sync', () async {
                    await bluetooth.choose(on);
                    return true;
                  }),
                ),
              ),
            ),
          ),
  );
}

/// What sync over Bluetooth does now, or what it still needs.
String bluetoothStatus(BluetoothSync bluetooth, Map<String, String> names) {
  if (!bluetooth.chosen) {
    return 'Syncs with paired phones nearby when there is no internet';
  }
  if (!bluetooth.granted) {
    return 'Not allowed yet. Turn it off and on, or allow it for Anthorum in '
        "Android's settings.";
  }
  if (!bluetooth.radioOn) return "This phone's Bluetooth is off";
  if (bluetooth.locationOff) {
    return 'Turn location on: this version of Android finds no phones '
        'without it';
  }
  final near = [
    for (final MapEntry(:key, :value) in bluetooth.links.entries)
      if (names[key] case final name?)
        value.speed == 0 ? name : '$name (${speedLabel(value.speed)})',
  ];
  if (near.isEmpty && bluetooth.faulty) {
    return 'Bluetooth does not work right now. Turn it off and on.';
  }
  return near.isEmpty
      ? 'Ready while Anthorum is open. Large files wait for a network.'
      : 'Connected to ${near.join(', ')}. Large files wait for a network.';
}

/// On a device's page: how fast Bluetooth was with it, and the way to the
/// faster kind while the slower one is connected.
class BluetoothSpeedTiles extends StatefulWidget {
  const BluetoothSpeedTiles({
    super.key,
    required this.bluetooth,
    required this.nodeId,
  });

  final BluetoothSync bluetooth;
  final String nodeId;

  @override
  State<BluetoothSpeedTiles> createState() => _BluetoothSpeedTilesState();
}

class _BluetoothSpeedTilesState extends State<BluetoothSpeedTiles> {
  bool _busy = false;

  Future<void> _faster() async {
    setState(() => _busy = true);
    var visible = false;
    await guarded(context, 'look for faster Bluetooth', () async {
      visible = await widget.bluetooth.faster(widget.nodeId);
      return true;
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (visible) {
      showSnack(context, 'The other phone looks for this one now.');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.bluetooth,
    builder: (context, _) {
      final link = widget.bluetooth.links[widget.nodeId];
      final measured = widget.bluetooth.speeds[widget.nodeId];
      return Column(
        children: [
          if (measured != null && measured.speed > 0)
            AppTile(
              icon: Icons.bluetooth,
              title: measured.classic
                  ? 'Speed over faster Bluetooth'
                  : 'Speed over Bluetooth',
              subtitle: [
                speedLabel(measured.speed),
                if (measured.at case final at?)
                  'measured ${deviceSinceLabel(at)}',
              ].join(' · '),
            ),
          if (link != null && !link.classic)
            AppTile(
              icon: Icons.speed,
              title: 'Use faster Bluetooth',
              subtitle:
                  'Once for two phones: this one can be seen for 2 minutes',
              enabled: !_busy,
              onTap: () => unawaited(_faster()),
            ),
        ],
      );
    },
  );
}
