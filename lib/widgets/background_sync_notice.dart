import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../vault_storage.dart';
import 'ds/app_tile.dart';
import 'constants.dart';
import 'snack.dart';

class BackgroundSyncNotice extends StatefulWidget {
  const BackgroundSyncNotice({super.key});

  @override
  State<BackgroundSyncNotice> createState() => _BackgroundSyncNoticeState();
}

class _BackgroundSyncNoticeState extends State<BackgroundSyncNotice>
    with WidgetsBindingObserver {
  bool? _ignoring;
  String _manufacturer = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final ignoring = await AndroidTreeVaultStorage.channel.invokeMethod<bool>(
        'isIgnoringBatteryOptimizations',
      );
      final manufacturer = await AndroidTreeVaultStorage.channel
          .invokeMethod<String>('deviceManufacturer');
      if (!mounted) return;
      setState(() {
        _ignoring = ignoring;
        _manufacturer = (manufacturer ?? '').toLowerCase();
      });
    } on PlatformException {
      // An unavailable status must not claim battery restrictions are enabled.
    } on MissingPluginException {
      // The bridge is unavailable in some test hosts.
    }
  }

  Future<void> _openSettings() async {
    try {
      await AndroidTreeVaultStorage.channel.invokeMethod<void>(
        'openBatterySettings',
      );
    } on PlatformException catch (error) {
      if (!mounted) return;
      showSnack(context, error.message ?? 'Battery settings are unavailable');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        _ignoring != false) {
      return const SizedBox.shrink();
    }
    final huawei = _manufacturer == 'huawei' || _manufacturer == 'honor';
    // Button below the text: beside it, the title wrapped to one word per
    // line on a phone.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        AppTile(
          icon: Icons.battery_alert_outlined,
          title: 'Background sync may stop',
          subtitle: 'Allow Anthorum to run in the background',
          onTap: _openSettings,
        ),
        if (huawei)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: kSpace16),
            child: SizedBox(
              width: double.infinity,
              child: Text(
                'Huawei: Settings > Battery > App launch > Anthorum > '
                'Manage manually, enable all',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        TextButton(
          onPressed: _openSettings,
          child: const Text('Battery settings'),
        ),
      ],
    );
  }
}

/// Asked once on Android when a vault first syncs with a server or another
/// device: battery saving can stop Anthorum in the background, and syncing with
/// it. Pops true for Open settings.
class KeepSyncingDialog extends StatelessWidget {
  const KeepSyncingDialog({super.key, this.manufacturer = ''});

  /// `Build.MANUFACTURER`, lower case: Huawei and Honor get their App launch
  /// steps, since EMUI stops apps that battery optimisation alone allows.
  final String manufacturer;

  bool get huawei => manufacturer == 'huawei' || manufacturer == 'honor';

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Keep Anthorum syncing'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'To save battery, Android can stop Anthorum in the background, and '
          'your devices stop syncing until you open it again. Let Anthorum run '
          'in the background.',
        ),
        if (huawei) ...[
          const SizedBox(height: kSpace16),
          Text(
            'Huawei: Settings > Battery > App launch > Anthorum: turn off '
            'Manage automatically, then turn on Auto-launch, Secondary '
            'launch and Run in background.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Not now'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, true),
        child: const Text('Open settings'),
      ),
    ],
  );
}

/// Whether Android lets Anthorum run in the background, and the maker's name;
/// null where the bridge is missing (not Android, tests).
Future<({bool ignoring, String manufacturer})?> backgroundSyncStatus() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
  try {
    final ignoring = await AndroidTreeVaultStorage.channel.invokeMethod<bool>(
      'isIgnoringBatteryOptimizations',
    );
    final manufacturer = await AndroidTreeVaultStorage.channel
        .invokeMethod<String>('deviceManufacturer');
    if (ignoring == null) return null;
    return (
      ignoring: ignoring,
      manufacturer: (manufacturer ?? '').toLowerCase(),
    );
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}

/// Opens Android's battery settings for Anthorum.
Future<void> openBatterySettings() =>
    AndroidTreeVaultStorage.channel.invokeMethod<void>('openBatterySettings');
