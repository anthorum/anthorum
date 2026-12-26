import 'package:material_ui/material_ui.dart';

import '../ai/ai_settings.dart';
import 'package:anthorum_ui/ds/constants.dart';

/// Which server does a job and with which model.
class AiServerModelFields extends StatelessWidget {
  const AiServerModelFields({
    super.key,
    required this.connections,
    required this.connection,
    required this.model,
    required this.models,
    required this.defaultServer,
    required this.autoModel,
    required this.onServer,
    required this.onModel,
    this.keyPrefix = '',
    this.enabled = true,
  });

  final List<AiConnection> connections;

  /// The chosen server and model; null means the default.
  final String? connection;
  final String? model;
  final Set<String> models;
  final String defaultServer;
  final String autoModel;
  final ValueChanged<String?> onServer;
  final ValueChanged<String?> onModel;
  final String keyPrefix;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      DropdownButtonFormField<String>(
        key: ValueKey(
          '${keyPrefix}server:$connection:${connections.map((c) => c.id).join('|')}',
        ),
        initialValue: connections.any((c) => c.id == connection)
            ? connection
            : null,
        decoration: const InputDecoration(labelText: 'Server'),
        isExpanded: true,
        items: [
          DropdownMenuItem(value: null, child: Text(defaultServer)),
          for (final c in connections)
            DropdownMenuItem(value: c.id, child: Text(aiServerName(c))),
        ],
        onChanged: enabled ? onServer : null,
      ),
      DropdownButtonFormField<String>(
        key: ValueKey(
          '${keyPrefix}model:$connection:$model:$autoModel:${models.join('|')}',
        ),
        initialValue: model,
        decoration: const InputDecoration(labelText: 'Model'),
        isExpanded: true,
        items: [
          DropdownMenuItem(value: null, child: Text(autoModel)),
          for (final name in models)
            DropdownMenuItem(value: name, child: Text(name)),
        ],
        onChanged: enabled ? onModel : null,
      ),
    ],
  );
}

String aiServerName(AiConnection connection) =>
    connection.label.isEmpty ? connection.id : connection.label;

/// When a job runs by itself: off, soon after writing, or at night.
class AiRunField extends StatelessWidget {
  const AiRunField({
    super.key,
    required this.mode,
    required this.onChanged,
    this.label = 'Run',
    this.help,
    this.off = 'Off',
  });

  final String? mode;
  final ValueChanged<String?>? onChanged;
  final String label;
  final String? help;
  final String off;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: kSpace16),
    child: DropdownButtonFormField<String>(
      key: ValueKey(mode),
      initialValue: switch (mode) {
        'watch' || 'schedule' => mode,
        _ => 'off',
      },
      decoration: InputDecoration(
        labelText: label,
        helperText: help,
        helperMaxLines: 3,
      ),
      isExpanded: true,
      items: [
        DropdownMenuItem(value: 'off', child: Text(off)),
        const DropdownMenuItem(
          value: 'watch',
          child: Text('A few minutes after you stop writing'),
        ),
        const DropdownMenuItem(
          value: 'schedule',
          child: Text('Every night at 03:00'),
        ),
      ],
      onChanged: onChanged,
    ),
  );
}
