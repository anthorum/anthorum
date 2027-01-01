// Feature: sync_versions
// Which texts of a page a program wrote with nobody there: the roadmap job, a
// repair the app makes by itself. Sync reads it before it asks a person to
// choose between two copies.

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'nfc.dart';
import 'storage.dart';
import 'write_turns.dart';

/// One `<year>-<month>.jsonl` file with a row per write. Sync joins the rows of
/// two devices.
const programWritesDir = '_system/program-writes';

String _month(DateTime at) => at.toIso8601String().substring(0, 7);

String _sha(String text) => sha256.convert(utf8.encode(text)).toString();

/// Says that the program [by] turned [before] into [after] at [path], with no
/// person taking part. Both are the whole text as it is on disk: a page that
/// also got something typed has another text, and then this says nothing.
Future<void> markProgramWrite(
  VaultStorage storage,
  String path, {
  required String before,
  required String after,
  required String by,
  DateTime? now,
}) async {
  if (before == after || !path.endsWith('.typ')) return;
  final at = (now ?? DateTime.now()).toUtc();
  final file = '$programWritesDir/${_month(at)}.jsonl';
  final row = jsonEncode({
    'at': at.toIso8601String(),
    'path': path,
    'from': _sha(before),
    'to': _sha(after),
    'by': by,
  });
  await storage.createDirectory(programWritesDir);
  await inWriteTurn(
    storage,
    file,
    () => storage.appendBytes(file, utf8.encode('$row\n')),
  );
}

/// What programs made of one page since a text that two devices had in common.
class ProgramTexts {
  const ProgramTexts._(this._written);

  /// The hash of each text, and when it was last written.
  final Map<String, DateTime> _written;

  /// When a program wrote the text with this [hash], and only programs wrote
  /// since the common text; null when that is not known.
  DateTime? writtenAt(String hash) => _written[hash];
}

/// Follows the rows of [path] from the text with the hash [base], which both
/// devices had, from [since] on. A row that can't be read says nothing: then
/// the text it was about counts as typed.
Future<ProgramTexts> loadProgramTexts(
  VaultStorage storage,
  String path, {
  required String base,
  required DateTime since,
}) async {
  final steps = <String, List<({String to, DateTime at})>>{};
  if (await storage.exists(programWritesDir)) {
    final first = _month(since.toUtc());
    for (final file in await storage.list(path: programWritesDir)) {
      final name = file.path.split('/').last;
      if (file.isDirectory ||
          !name.endsWith('.jsonl') ||
          name.compareTo(first) < 0) {
        continue;
      }
      final text = utf8.decode(
        await storage.readBytes(file.path),
        allowMalformed: true,
      );
      for (final line in const LineSplitter().convert(text)) {
        try {
          if (jsonDecode(line) case {
            'at': final String at,
            'path': final String page,
            'from': final String from,
            'to': final String to,
          } when nfcPath(page) == nfcPath(path)) {
            final time = DateTime.parse(at);
            if (time.isBefore(since)) continue;
            (steps[from] ??= []).add((to: to, at: time));
          }
        } on FormatException {
          continue;
        }
      }
    }
  }
  final written = <String, DateTime>{};
  // When programs first made each text. A write from before that was made of
  // the same text typed by a person, so it says nothing.
  final reached = {base: since};
  final open = [base];
  while (open.isNotEmpty) {
    final from = open.removeLast();
    for (final step in steps[from] ?? const <({String to, DateTime at})>[]) {
      if (step.at.isBefore(reached[from]!)) continue;
      final first = reached[step.to];
      if (first == null || step.at.isBefore(first)) {
        reached[step.to] = step.at;
        open.add(step.to);
      }
      final last = written[step.to];
      if (last == null || step.at.isAfter(last)) written[step.to] = step.at;
    }
  }
  return ProgramTexts._(written);
}
