import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart' show ShortCommand;

import '../../short_command_registry.dart';
import 'settings_page.dart';

/// Settings > Extensions > Short commands (ADR 0005): every extension's slash
/// commands with their help, as the slash menu offers them.
class CommandsPage extends StatelessWidget {
  const CommandsPage({super.key});

  @override
  Widget build(
    BuildContext context,
  ) => ValueListenableBuilder<List<ShortCommand>>(
    valueListenable: shortCommandRegistry,
    builder: (context, commands, _) {
      final children = <Widget>[
        const ListTile(
          subtitle: Text(
            'Type / in a note and pick a command. It writes the text shown, '
            'which Anthorum reads like anything you type.',
          ),
        ),
      ];
      String? current;
      for (final command in commands) {
        if (command.extension != current) {
          current = command.extension;
          children.add(
            ListTile(
              key: ValueKey('commands-extension-${command.extension}'),
              title: Text(command.extensionName),
            ),
          );
        }
        children.add(
          ListTile(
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
          ),
        );
      }
      return SettingsPage(title: 'Short commands', children: children);
    },
  );
}
