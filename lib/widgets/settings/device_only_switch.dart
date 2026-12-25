import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/storage.dart';

import '../../settings_path.dart';
import '../dialogs.dart';
import '../snack.dart';

class DeviceOnlySwitch extends StatefulWidget {
  const DeviceOnlySwitch({
    super.key,
    required this.storage,
    required this.sharedPath,
  });

  final VaultStorage storage;
  final String sharedPath;

  @override
  State<DeviceOnlySwitch> createState() => _DeviceOnlySwitchState();
}

class _DeviceOnlySwitchState extends State<DeviceOnlySwitch> {
  bool? _enabled;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(DeviceOnlySwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.storage != widget.storage ||
        oldWidget.sharedPath != widget.sharedPath) {
      _enabled = null;
      _load();
    }
  }

  Future<void> _load() async {
    final path = await settingsPathFor(widget.storage, widget.sharedPath);
    if (mounted) setState(() => _enabled = path != widget.sharedPath);
  }

  Future<void> _change(bool enabled) async {
    if (!enabled &&
        !await showConfirmDialog(
          context,
          title: 'Use these settings on all your devices?',
          message:
              'The settings of this device replace the shared ones, also on '
              'your other devices.',
          confirmLabel: 'Use everywhere',
          destructive: true,
        )) {
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await setSettingsDeviceOnly(widget.storage, widget.sharedPath, enabled);
      if (mounted) setState(() => _enabled = enabled);
    } catch (error, stack) {
      if (mounted) {
        showError(
          ScaffoldMessenger.of(context),
          'change where the settings are kept',
          error,
          stack: stack,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SwitchListTile(
    title: const Text('This device only'),
    subtitle: const Text('Off: shared across your devices through the vault'),
    value: _enabled ?? false,
    onChanged: _enabled == null || _busy ? null : _change,
  );
}
