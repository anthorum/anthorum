// Feature: editor
// Surface: editor
/// The rows of the editor's popup: pages to mention, and commands or detail
/// names.
library;

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/loading.dart';

import '../controlled_editor.dart' show MagicAction;
import '../editor_autocomplete.dart';
import '../short_command_registry.dart';
import 'editor_choices.dart';

class MentionList extends StatelessWidget {
  const MentionList({
    super.key,
    required this.items,
    required this.highlighted,
    required this.loading,
    required this.onSelect,
  });

  final List<MentionSuggestion> items;
  final int highlighted;
  final bool loading;
  final ValueChanged<MentionSuggestion> onSelect;

  @override
  Widget build(BuildContext context) {
    if (loading && items.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(kSpace16),
        child: LoadingIndicator(size: kIconSmall, strokeWidth: 2),
      );
    }
    if (items.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(kSpace16),
        child: Text('No matches'),
      );
    }
    return ListView.builder(
      key: const Key('autocomplete-mention-list'),
      padding: EdgeInsets.zero,
      shrinkWrap: true,
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        return ListTile(
          key: Key(
            'autocomplete-mention-${item.key}${item.create && item.noteKind != null ? '-${item.noteKind}' : ''}',
          ),
          minTileHeight: 48,
          dense: true,
          tileColor: index == highlighted
              ? Theme.of(context).colorScheme.surfaceContainerHighest
              : null,
          leading: Icon(
            item.create
                ? Icons.add_circle_outline
                : item.kind == MentionKind.concept
                ? Icons.tag
                // The note's own kind, so a project reads as a project and an
                // imported article as an article.
                : iconForKind(item.noteKind),
          ),
          title: Text(item.title),
          // A raw id ("md-3b7a2305beedce32") tells the user nothing, and two
          // scraped copies of one page are otherwise identical rows.
          subtitle: Text(
            item.subtitle ?? item.id,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => onSelect(item),
        );
      },
    );
  }
}

/// [names] first, then [actions]. With [details] the names are detail names,
/// else commands typed after `/`.
class CommandList extends StatelessWidget {
  const CommandList({
    super.key,
    required this.details,
    required this.names,
    required this.actions,
    required this.highlighted,
    required this.onName,
    required this.onAction,
  });

  final bool details;
  final List<String> names;
  final List<MagicAction> actions;
  final int highlighted;
  final ValueChanged<String> onName;
  final ValueChanged<MagicAction> onAction;

  @override
  Widget build(BuildContext context) {
    if (actions.isEmpty && names.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(kSpace16),
        child: Text('No matching commands'),
      );
    }
    return ListView.builder(
      key: const Key('autocomplete-command-list'),
      padding: EdgeInsets.zero,
      shrinkWrap: true,
      itemCount: names.length + actions.length,
      itemBuilder: (context, index) {
        if (details) {
          final name = names[index];
          return ListTile(
            key: Key('autocomplete-detail-$name'),
            minTileHeight: 48,
            dense: true,
            selected: highlighted == index,
            leading: const Icon(Icons.label_outline),
            title: Text(name),
            onTap: () => onName(name),
          );
        }
        if (index < names.length) {
          final command = names[index];
          return ListTile(
            key: Key('autocomplete-task-$command'),
            minTileHeight: 48,
            dense: true,
            selected: highlighted == index,
            leading: Icon(
              shortCommandNamed(command) == null
                  ? Icons.task_alt
                  : Icons.extension_outlined,
            ),
            title: Text(command == 'task' ? 'Task' : '/$command'),
            subtitle: command == 'task'
                ? const Text('/task')
                : switch (shortCommandNamed(command)) {
                    final short? => Text(short.help),
                    null => null,
                  },
            onTap: () => onName(command),
          );
        }
        final action = actions[index - names.length];
        final display = kMagicActionDisplay[action];
        return ListTile(
          key: Key('autocomplete-command-${action.name}'),
          minTileHeight: 48,
          dense: true,
          tileColor: index == highlighted
              ? Theme.of(context).colorScheme.surfaceContainerHighest
              : null,
          leading: Icon(display?.$1 ?? Icons.bolt),
          title: Text(display?.$2 ?? action.name),
          onTap: () => onAction(action),
        );
      },
    );
  }
}
