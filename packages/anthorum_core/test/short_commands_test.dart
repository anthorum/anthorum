import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

// SC.3 (ADR 0005): extensions declare short commands as data.
Map<String, Uint8List> pack(Object? commands) {
  Uint8List b(String s) => Uint8List.fromList(utf8.encode(s));
  final note = b('= Lesson\n');
  return {
    'notes/1.typ': note,
    'manifest.json': b(
      jsonEncode({
        'schema': 1,
        'id': 'chem',
        'name': 'Chemistry',
        'version': '1',
        'commands': commands,
        'files': [
          {'path': 'notes/1.typ', 'sha256': sha256.convert(note).toString()},
        ],
      }),
    ),
  };
}

void main() {
  test('built-in commands: OLT loan, GitHub issues, the four PT tags', () {
    expect(builtInShortCommands.map((c) => '${c.extension}:${c.name}'), [
      'olt:loan',
      'github:bug',
      'github:featurerequest',
      'github:feature',
      'pt:pt',
      'pt:pt-audio',
      'pt:pt-ask',
      'pt:pt-ask-audio',
    ]);
    expect(
      builtInShortCommands.every(
        (c) => c.help.isNotEmpty && c.writes.isNotEmpty,
      ),
      isTrue,
    );
  });

  test('malformed commands are refused with a reason', () {
    Object? reason(Object? json) {
      try {
        parseShortCommands(json, extension: 'x', extensionName: 'X');
        return null;
      } on FormatException catch (e) {
        return e.message;
      }
    }

    expect(reason(null), isNull);
    expect(reason('x'), 'commands must be a list');
    expect(
      reason([
        {'name': 'Bad', 'help': 'h', 'writes': 'w'},
      ]),
      'Command name must match [a-z][a-z0-9-]',
    );
    expect(
      reason([
        {'name': 'done', 'help': 'h', 'writes': 'w'},
      ]),
      'Command name is reserved: done',
    );
    expect(
      reason([
        {'name': 'x', 'help': '', 'writes': 'w'},
      ]),
      'Command x needs help (up to 120 characters)',
    );
    expect(
      reason([
        {'name': 'x', 'help': 'h', 'writes': 'a\nb'},
      ]),
      'Command x needs one line of writes',
    );
    expect(
      reason([
        {'name': 'x', 'help': 'h', 'writes': 'w'},
        {'name': 'x', 'help': 'h', 'writes': 'w'},
      ]),
      'Duplicate command: x',
    );
    expect(
      () => ModulePack.parse(
        pack([
          {'name': 'BAD'},
        ]),
      ),
      throwsFormatException,
    );
  });

  test(
    'an installed pack adds its commands; built-ins keep their names',
    () async {
      final dir = await Directory.systemTemp.createTemp('short_commands_');
      addTearDown(() => dir.delete(recursive: true));
      final storage = LocalVaultStorage(dir);
      final parsed = ModulePack.parse(
        pack([
          {
            'name': 'element',
            'help': 'Link a chemical element',
            'writes': '#element ',
            'example': 'Today: #element Fe',
          },
          {'name': 'loan', 'help': 'Not this one', 'writes': 'x'},
        ]),
      );
      await installModule(storage, parsed, DateTime.utc(2026, 12, 11));
      await writeExtensionChoice(storage, 'olt', true);
      await writeExtensionChoice(storage, 'dev', true);
      await storage.writeText(moduleRecordPath('my-portuguese'), '{}');
      final commands = await loadShortCommands(storage);
      expect(commands.map((c) => c.name), [
        'loan',
        'bug',
        'featurerequest',
        'feature',
        'pt',
        'pt-audio',
        'pt-ask',
        'pt-ask-audio',
        'element',
      ]);
      expect(commands.first.extension, 'olt');
      expect(commands.last.extensionName, 'Chemistry');
      expect(
        shortCommandsHelp([commands.first, commands.last]),
        'OpenLabTwin\n'
        '/loan: Lend equipment: who, then the items. Writes "/loan". '
        'Example: - 17:38 student Petya 20262033 /loan esp32, ultrasonic sensor\n'
        '\n'
        'Chemistry\n'
        '/element: Link a chemical element. Writes "#element". '
        'Example: Today: #element Fe\n',
      );
    },
  );

  test('no modules folder: only the built-ins', () async {
    final dir = await Directory.systemTemp.createTemp('short_commands_');
    addTearDown(() => dir.delete(recursive: true));
    await writeExtensionChoice(LocalVaultStorage(dir), 'olt', true);
    await writeExtensionChoice(LocalVaultStorage(dir), 'dev', true);
    await LocalVaultStorage(
      dir,
    ).writeText(moduleRecordPath('my-portuguese'), '{}');
    expect(
      (await loadShortCommands(LocalVaultStorage(dir))).length,
      builtInShortCommands.length,
    );
  });

  test('OpenLabTwin starts off: no /loan until the vault turns it on, and '
      'a pack still cannot take the name (EXT.3)', () async {
    final dir = await Directory.systemTemp.createTemp('short_commands_');
    addTearDown(() => dir.delete(recursive: true));
    final storage = LocalVaultStorage(dir);
    await installModule(
      storage,
      ModulePack.parse(
        pack([
          {'name': 'loan', 'help': 'Not this one', 'writes': 'x'},
        ]),
      ),
      DateTime.utc(2026, 12, 14),
    );
    var names = (await loadShortCommands(storage)).map((c) => c.name);
    expect(names, isNot(contains('loan')));
    // GitHub issue commands belong to Developer, off in a new vault (CX.3).
    expect(names, isNot(contains('bug')));
    expect(await extensionEnabled(storage, 'olt'), isFalse);
    expect(await extensionEnabled(storage, 'github'), isTrue);

    await writeExtensionChoice(storage, 'olt', true);
    names = (await loadShortCommands(storage)).map((c) => c.name);
    expect(names.first, 'loan');
    expect(await extensionEnabled(storage, 'olt'), isTrue);

    await writeExtensionChoice(storage, 'olt', false);
    expect(await readExtensionChoices(storage), {'olt': false});

    await writeExtensionChoice(storage, 'dev', true);
    expect(
      (await loadShortCommands(storage)).map((c) => c.name),
      contains('bug'),
    );
    expect(
      (await loadShortCommands(storage)).map((c) => c.name),
      isNot(contains('loan')),
    );
  });

  test('/pt commands show only with the Meu português pack (EXT.6)', () async {
    final dir = await Directory.systemTemp.createTemp('short_commands_');
    addTearDown(() => dir.delete(recursive: true));
    final storage = LocalVaultStorage(dir);
    var names = (await loadShortCommands(storage)).map((c) => c.name);
    expect(names.where((n) => n.startsWith('pt')), isEmpty);
    await storage.writeText(
      moduleRecordPath('my-portuguese'),
      jsonEncode({'id': 'my-portuguese', 'name': 'Meu português'}),
    );
    names = (await loadShortCommands(storage)).map((c) => c.name);
    expect(names, containsAll(['pt', 'pt-audio', 'pt-ask', 'pt-ask-audio']));
  });
}
