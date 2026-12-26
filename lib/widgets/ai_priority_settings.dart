import 'package:material_ui/material_ui.dart';

import '../ai/ai_settings.dart';
import 'package:anthorum_ui/ds/constants.dart';

/// Connection order of the tasks whose worker walks a list of connections.
class AiPrioritySection extends StatelessWidget {
  const AiPrioritySection({
    super.key,
    required this.settings,
    required this.onChanged,
  });
  final AiSettings settings;
  final ValueChanged<AiSettings> onChanged;

  static const _blocks = [
    ('translate', 'Translation'),
    ('enrich', 'Links'),
    ('phrases', 'Phrases'),
  ];

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const ListTile(
        leading: Icon(Icons.low_priority),
        title: Text('Connection order'),
      ),
      for (final (task, title) in _blocks) _block(context, task, title),
    ],
  );

  Widget _block(BuildContext context, String task, String title) {
    final theme = Theme.of(context);
    final order = settings.priorityFor(task);
    final byId = {for (final c in settings.connections) c.id: c};
    final free = [
      for (final c in settings.connections)
        if (!order.contains(c.id)) c,
    ];
    void set(List<String> next) => onChanged(settings.withPriority(task, next));
    return Column(
      key: ValueKey('priority-$task'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          title: Text(title, style: theme.textTheme.titleSmall),
          trailing: free.isEmpty
              ? null
              : PopupMenuButton<String>(
                  key: ValueKey('priority-$task-add'),
                  tooltip: 'Add connection',
                  icon: const Icon(Icons.add),
                  onSelected: (id) => set([...order, id]),
                  itemBuilder: (_) => [
                    for (final c in free)
                      PopupMenuItem(
                        value: c.id,
                        child: Text(c.label.isEmpty ? c.id : c.label),
                      ),
                  ],
                ),
        ),
        if (order.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: kSpace16),
            child: Text(
              'Not set: the task uses its own server',
              style: theme.textTheme.bodySmall,
            ),
          ),
        for (final (i, id) in order.indexed)
          ListTile(
            leading: Text('${i + 1}', style: theme.textTheme.titleMedium),
            title: Text(
              byId[id] == null || byId[id]!.label.isEmpty
                  ? id
                  : byId[id]!.label,
            ),
            subtitle: switch (byId[id]) {
              null => const Text('Not configured'),
              AiConnection(cloud: true) => const Text(
                'Sends your text off-device',
              ),
              _ => null,
            },
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  key: ValueKey('priority-$task-up-$id'),
                  tooltip: 'Move up',
                  icon: const Icon(Icons.arrow_upward),
                  onPressed: i == 0 ? null : () => set(_moved(order, i, -1)),
                ),
                IconButton(
                  key: ValueKey('priority-$task-down-$id'),
                  tooltip: 'Move down',
                  icon: const Icon(Icons.arrow_downward),
                  onPressed: i == order.length - 1
                      ? null
                      : () => set(_moved(order, i, 1)),
                ),
                IconButton(
                  key: ValueKey('priority-$task-remove-$id'),
                  tooltip: 'Remove',
                  icon: const Icon(Icons.remove_circle_outline),
                  onPressed: () => set([...order]..removeAt(i)),
                ),
              ],
            ),
          ),
        if (order.any((id) => byId[id]?.cloud ?? false))
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: kSpace16),
            child: Text(
              'Page text leaves this device when an earlier connection fails',
              style: theme.textTheme.bodySmall,
            ),
          ),
      ],
    );
  }

  static List<String> _moved(List<String> order, int i, int by) {
    final next = [...order];
    next.insert(i + by, next.removeAt(i));
    return next;
  }
}
