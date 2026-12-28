import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show ShortCommand, commandGroupExtension;

import '../../short_command_registry.dart';
import 'settings_page.dart';

/// The slash commands of one extension, with their help, as the slash menu
/// offers them (ADR 0005). Each extension's page lists its own; a pack's
/// commands open from its row in Settings > Extensions.
List<ShortCommand> commandsOf(String extension, List<ShortCommand> commands) =>
    [
      for (final command in commands)
        if ((commandGroupExtension[command.extension] ?? command.extension) ==
            extension)
          command,
    ];

/// One command as a list row: `/name`, its help, what it writes.
Widget commandTile(ShortCommand command) => ListTile(
  key: ValueKey('commands-${command.name}'),
  leading: const Icon(Icons.extension_outlined),
  title: Text('/${command.name}'),
  subtitle: Text(
    [
      command.help,
      'Writes ${command.writes.trim()}',
      if (command.example != null) 'e.g. ${command.example}',
    ].join('\n'),
  ),
  isThreeLine: command.example != null,
);

// Frame: settings_commands
/// Short commands (ADR 0005): every extension's slash commands, or only
/// [extension]'s (a pack's page) under [title].
class CommandsPage extends StatelessWidget {
  const CommandsPage({super.key, this.extension, this.title});

  final String? extension;
  final String? title;

  @override
  Widget build(
    BuildContext context,
  ) => ValueListenableBuilder<List<ShortCommand>>(
    valueListenable: shortCommandRegistry,
    builder: (context, commands, _) {
      final children = <Widget>[
        const ListTile(
          subtitle: Text(
            'Type / in a page and pick a command. It writes the text shown, '
            'which Anthorum reads like anything you type.',
          ),
        ),
      ];
      String? current;
      final shown = extension == null
          ? commands
          : commandsOf(extension!, commands);
      if (shown.isEmpty) {
        children.add(const ListTile(title: Text('No short commands')));
      }
      for (final command in shown) {
        if (command.extension != current) {
          current = command.extension;
          children.add(
            ListTile(
              key: ValueKey('commands-extension-${command.extension}'),
              title: Text(command.extensionName),
            ),
          );
        }
        children.add(commandTile(command));
      }
      return SettingsPage(title: title ?? 'Short commands', children: children);
    },
  );
}
