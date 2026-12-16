import 'package:flutter/foundation.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show ShortCommand, builtInShortCommands, githubIssueMarkers;

/// The open vault's short commands (ADR 0005): built-ins plus installed packs.
/// The workspace refreshes it with the kind registry; the slash menu and the
/// Commands page read it.
final shortCommandRegistry = ValueNotifier<List<ShortCommand>>(
  builtInShortCommands,
);

ShortCommand? shortCommandNamed(String name) {
  for (final command in shortCommandRegistry.value) {
    if (command.name == name) return command;
  }
  return null;
}

/// Whether a line of editor text carries a GitHub issue marker (`@fixit`,
/// `@featurerequest`, or the word as a link title), so `/done` there writes
/// `@done` instead of making a task (ADR 0005, SC.5b).
bool isIssueLineText(String line) => RegExp(
  '(?<![\\p{L}\\p{N}_])(?:${githubIssueMarkers.keys.join('|')})(?![\\p{L}\\p{N}_])',
  unicode: true,
  caseSensitive: false,
).hasMatch(line);

/// The line of [text] that holds [offset].
String lineAround(String text, int offset) {
  final at = offset.clamp(0, text.length);
  final start = at == 0 ? 0 : text.lastIndexOf('\n', at - 1) + 1;
  final end = text.indexOf('\n', at);
  return text.substring(start, end < 0 ? text.length : end);
}
