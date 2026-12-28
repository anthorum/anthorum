// Surface: settingsAi
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'package:anthorum_ui/ds/snack.dart';

/// Whether agents connected to this vault only suggest changes to pages
/// (SL.8). Shared by all devices, since the rule belongs to the vault.
class AgentWritesSwitch extends StatefulWidget {
  const AgentWritesSwitch({super.key, required this.storage});

  final VaultStorage storage;

  @override
  State<AgentWritesSwitch> createState() => _AgentWritesSwitchState();
}

class _AgentWritesSwitchState extends State<AgentWritesSwitch> {
  AgentWrites? _rule;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AgentWritesSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.storage != widget.storage) {
      _rule = null;
      _load();
    }
  }

  Future<void> _load() async {
    final storage = widget.storage;
    final rule = await readAgentWrites(storage);
    if (mounted && storage == widget.storage) setState(() => _rule = rule);
  }

  Future<void> _change(bool propose) async {
    final rule = AgentWrites(propose: propose, direct: _rule!.direct);
    setState(() => _busy = true);
    try {
      await writeAgentWrites(widget.storage, rule);
      if (mounted) setState(() => _rule = rule);
    } catch (error, stack) {
      if (mounted) {
        showError(
          ScaffoldMessenger.of(context),
          'change the setting',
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
    title: const Text('Agents only suggest changes'),
    subtitle: const Text('You accept each one in Incoming'),
    value: _rule?.propose ?? false,
    onChanged: _rule == null || _busy ? null : _change,
  );
}
