import 'dart:convert';

import 'extension_settings.dart';
import 'module_pack.dart' show moduleRecordPath;
import 'storage.dart';

/// A slash command an extension declares (ADR 0005): data only. Picking it in
/// the slash menu writes [writes] where `/name` was typed; nothing executes.
/// The same list feeds the menu, the Commands help page and the MCP server.
class ShortCommand {
  const ShortCommand({
    required this.name,
    required this.help,
    required this.writes,
    required this.extension,
    required this.extensionName,
    this.example,
  });

  /// Without the slash: `loan`, `pt-audio`.
  final String name;
  final String help;

  /// Text written in place of `/name`.
  final String writes;
  final String? example;
  final String extension;
  final String extensionName;

  Map<String, Object?> toJson() => {
    'name': name,
    'help': help,
    'writes': writes,
    if (example != null) 'example': example,
    'extension': extension,
  };
}

/// The editor's own task commands; an extension cannot take these names.
const reservedShortCommandNames = {
  'todo',
  'task',
  'doing',
  'done',
  'cancel',
  'a',
  'b',
  'c',
  'urgent',
  'due',
  'scheduled',
  'deadline',
  'repeat',
  'priority',
};

final _namePattern = RegExp(r'^[a-z][a-z0-9-]{0,31}$');

/// Reads a `commands` list (a pack manifest or a module record). Throws
/// [FormatException] on a malformed entry.
List<ShortCommand> parseShortCommands(
  Object? json, {
  required String extension,
  required String extensionName,
}) {
  if (json == null) return const [];
  if (json is! List) throw const FormatException('commands must be a list');
  final commands = <ShortCommand>[];
  for (final entry in json) {
    if (entry is! Map) {
      throw const FormatException('Each command must be an object');
    }
    final name = entry['name'];
    final help = entry['help'];
    final writes = entry['writes'];
    final example = entry['example'];
    if (name is! String || !_namePattern.hasMatch(name)) {
      throw const FormatException('Command name must match [a-z][a-z0-9-]');
    }
    if (reservedShortCommandNames.contains(name)) {
      throw FormatException('Command name is reserved: $name');
    }
    if (help is! String || help.trim().isEmpty || help.length > 120) {
      throw FormatException('Command $name needs help (up to 120 characters)');
    }
    if (writes is! String ||
        writes.isEmpty ||
        writes.length > 200 ||
        writes.contains('\n')) {
      throw FormatException('Command $name needs one line of writes');
    }
    if (example != null && (example is! String || example.contains('\n'))) {
      throw FormatException('Command $name: example must be one line');
    }
    if (commands.any((c) => c.name == name)) {
      throw FormatException('Duplicate command: $name');
    }
    commands.add(
      ShortCommand(
        name: name,
        help: help.trim(),
        writes: writes,
        example: example as String?,
        extension: extension,
        extensionName: extensionName,
      ),
    );
  }
  return commands;
}

/// Commands of the extensions built into Anthorum.
const builtInShortCommands = [
  ShortCommand(
    name: 'loan',
    help: 'Lend equipment: who, then the items',
    writes: '/loan ',
    example: '- 17:38 student Petya 20262033 /loan esp32, ultrasonic sensor',
    extension: 'olt',
    extensionName: 'OpenLabTwin',
  ),
  ShortCommand(
    name: 'bug',
    help: 'Issue for a project: name the project, then the bug',
    writes: '@fixit ',
    example: 'Anthorum /bug crash when saving a table',
    extension: 'github',
    extensionName: 'GitHub issues',
  ),
  ShortCommand(
    name: 'featurerequest',
    help: 'Feature request for a project: name the project, then the idea',
    writes: '@featurerequest ',
    example: 'Anthorum /featurerequest dark mode for boards',
    extension: 'github',
    extensionName: 'GitHub issues',
  ),
  ShortCommand(
    name: 'feature',
    help: 'Same as /featurerequest',
    writes: '@featurerequest ',
    example: 'Anthorum /feature dark mode for boards',
    extension: 'github',
    extensionName: 'GitHub issues',
  ),
  ShortCommand(
    name: 'pt',
    help: 'Portuguese phrase note from the lines above',
    writes: '#pt',
    example: 'Хочу кофе #pt',
    extension: 'pt',
    extensionName: 'Meu português',
  ),
  ShortCommand(
    name: 'pt-audio',
    help: 'Portuguese phrase note with a recording',
    writes: '#pt-audio',
    example: 'Fui ao médico #pt-audio',
    extension: 'pt',
    extensionName: 'Meu português',
  ),
  ShortCommand(
    name: 'pt-ask',
    help: 'Ask how to answer this in Portuguese',
    writes: '#pt-ask',
    example: 'Как отвечать? #pt-ask',
    extension: 'pt',
    extensionName: 'Meu português',
  ),
  ShortCommand(
    name: 'pt-ask-audio',
    help: 'Ask how to answer, with a recording of the replies',
    writes: '#pt-ask-audio',
    extension: 'pt',
    extensionName: 'Meu português',
  ),
];

/// Issue markers the GitHub commands write, with their default GitHub label
/// (a kinds.json `github_label` still wins).
const githubIssueMarkers = {'fixit': 'bug', 'featurerequest': 'enhancement'};

/// Built-in commands, then those of installed packs (their module record's
/// `commands`). A pack command never replaces an earlier one of the same
/// name; an unreadable record is skipped. Commands of an optional built-in
/// extension the vault has not switched on are left out (EXT.3), and so are
/// those of a personal pack the vault does not have (EXT.6).
Future<List<ShortCommand>> loadShortCommands(VaultStorage storage) async {
  final choices = await readExtensionChoices(storage);
  final installedPacks = <String>{};
  for (final entry in builtInExtensionPacks.entries) {
    try {
      if (await storage.exists(moduleRecordPath(entry.value))) {
        installedPacks.add(entry.key);
      }
    } catch (_) {
      // Unreadable: the pack's commands stay hidden.
    }
  }
  final commands = [
    for (final command in builtInShortCommands)
      if (extensionOn(
            choices,
            commandGroupExtension[command.extension] ?? command.extension,
          ) &&
          (!builtInExtensionPacks.containsKey(command.extension) ||
              installedPacks.contains(command.extension)))
        command,
  ];
  List<VaultStorageEntry> entries;
  try {
    entries = await storage.list(path: '_system/modules');
  } catch (_) {
    return commands;
  }
  entries.sort((a, b) => a.path.compareTo(b.path));
  for (final entry in entries) {
    if (entry.isDirectory || !entry.path.endsWith('.json')) continue;
    try {
      final record = jsonDecode(await storage.readText(entry.path));
      if (record is! Map || record['commands'] == null) continue;
      final id = entry.path
          .split('/')
          .last
          .replaceFirst(RegExp(r'\.json$'), '');
      if (moduleRecordPath(id) != entry.path) continue;
      for (final command in parseShortCommands(
        record['commands'],
        extension: id,
        extensionName: (record['name'] as String?) ?? id,
      )) {
        // A built-in name stays reserved while its extension is off.
        if (!builtInShortCommands.any((c) => c.name == command.name) &&
            !commands.any((c) => c.name == command.name)) {
          commands.add(command);
        }
      }
    } catch (_) {
      // One broken pack record does not hide the other commands.
    }
  }
  return commands;
}

/// Plain-text help: one block per extension, one line per command.
String shortCommandsHelp(List<ShortCommand> commands) {
  final out = StringBuffer();
  String? current;
  for (final command in commands) {
    if (command.extension != current) {
      if (current != null) out.writeln();
      out.writeln(command.extensionName);
      current = command.extension;
    }
    out.write(
      '/${command.name}: ${command.help}. Writes "${command.writes.trim()}".',
    );
    if (command.example != null) out.write(' Example: ${command.example}');
    out.writeln();
  }
  return out.toString();
}
