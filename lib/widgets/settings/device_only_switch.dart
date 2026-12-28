// Surface: design system
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/storage.dart';

import 'package:anthorum_ui/settings_path.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/dialogs.dart';

// No frame: a row inside a settings page; it asks with the shared question (askYesOrNo)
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
    await guarded(context, 'change where these settings are kept', () async {
      await setSettingsDeviceOnly(widget.storage, widget.sharedPath, enabled);
      if (mounted) setState(() => _enabled = enabled);
      return true;
    });
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => SwitchListTile(
    title: const Text('This device only'),
    subtitle: const Text('Off: shared across your devices through the vault'),
    value: _enabled ?? false,
    onChanged: _enabled == null || _busy ? null : _change,
  );
}
