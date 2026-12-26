import 'dart:io';

import 'package:anthorum_core/src/command_docs.dart';
import 'package:test/test.dart';

import '../../bin/mcp.dart' show mcpTools;

const _again =
    'run `dart run tool/command_docs.dart` in packages/anthorum_core';

/// Line endings of a Windows checkout do not count.
String _read(String path) =>
    File(path).readAsStringSync().replaceAll('\r\n', '\n');

void main() {
  final commands = [for (final group in cliCommandGroups.values) ...group];

  test('the table and the switch of runAnthorum name the same commands', () {
    final source = _read('bin/anthorum.dart');
    final from = source.indexOf('return switch (command) {');
    final cases = source.substring(from, source.indexOf('_ => throw', from));
    final switched = [
      for (final match in RegExp(r"'([a-z-]+)' =>").allMatches(cases))
        match[1]!,
    ];
    expect(switched, isNotEmpty);
    expect([
      for (final command in commands) command.name,
    ], unorderedEquals(switched));
  });

  test('every command has its own usage and help', () {
    for (final command in commands) {
      expect(command.usage, isNotEmpty, reason: command.name);
      expect(command.help, isNotEmpty, reason: command.name);
      for (final line in command.usage) {
        expect(line, startsWith('anthorum ${command.name} '));
      }
      for (final line in command.help) {
        expect(line.replaceAll(RegExp('`[^`]*`'), ''), isNot(contains('<')));
      }
    }
  });

  test('docs/commands.md is made from the table', () {
    expect(
      _read('../../docs/commands.md'),
      commandsMarkdown(),
      reason: 'docs/commands.md differs: $_again',
    );
  });

  test('the tool table of docs/mcp.md is made from mcpTools', () {
    final document = _read('../../docs/mcp.md');
    expect(
      document,
      withMcpToolTable(document, mcpTools),
      reason: 'docs/mcp.md differs: $_again',
    );
  });
}
