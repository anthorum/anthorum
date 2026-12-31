// Feature: pages
// `anthorum rename-page` and `join-pages`. They change no page: they leave a
// request (page_requests.dart) that the open app carries out.

import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';

/// The app has a request in hand, but gave no answer in time.
const pageStillWorking = 75;

/// Prints the refusals below the vault at [root] that no command waited for
/// (`--later`), and removes every answer that is left.
Future<void> tellRefusals(Directory root) async {
  final folder = Directory('${root.path}/$pageRequestsDir');
  if (!await folder.exists()) return;
  // A command that runs beside this one reads its answer within a moment.
  final before = DateTime.now().subtract(const Duration(minutes: 1));
  await for (final file in folder.list()) {
    if (file is! File || !file.path.endsWith('.done')) continue;
    try {
      if (!(await file.lastModified()).isBefore(before)) continue;
      final said = parsePageAnswer(await file.readAsString());
      if (!said.ok) stderr.writeln('An earlier request: ${said.message}');
      await file.delete();
    } on Exception {
      // Read by another command, or no answer: the app removes it.
    }
  }
}

/// The exit code, or null when [arguments] are not those of [command].
/// [environment] can shorten the two waits. [say] and [complain] get the lines;
/// for the MCP server, whose stdout is the protocol.
Future<int?> runPageCommand(
  String command,
  List<String> arguments, {
  Map<String, String>? environment,
  void Function(Object line)? say,
  void Function(Object line)? complain,
}) async {
  final tell = say ?? stdout.writeln, fail = complain ?? stderr.writeln;
  final args = [...arguments];
  final later = args.remove('--later');
  final join = command == 'join-pages';
  if (args.length != 3 ||
      args.take(join ? 3 : 2).any((arg) => arg.startsWith('--'))) {
    return null;
  }
  final root = Directory(args.first).absolute;
  final storage = LocalVaultStorage(root);
  if ((await inspectVaultStorage(storage)).kind !=
      VaultStorageKind.validVault) {
    throw StateError('Anthorum vault marker is missing or invalid');
  }
  final pages = [
    await for (final (:path, :source) in readNoteFiles(root))
      (note: scanNote(path, source), source: source),
  ];

  /// The one page that [name] means: its vault path, id or title.
  ({NoteRef note, String source})? find(String name) {
    var found = pages.where((p) => p.note.path == name).toList();
    if (found.isEmpty) {
      found = pages.where((p) => p.note.id == name).toList();
    }
    if (found.isEmpty) {
      final title = name.toLowerCase();
      found = pages.where((p) => p.note.title.toLowerCase() == title).toList();
    }
    if (found.length != 1) {
      fail(
        found.isEmpty
            ? '$command: no page "$name"'
            : '$command: ${found.length} pages are "$name":',
      );
      for (final page in found) {
        fail('  ${page.note.path}');
      }
      return null;
    }
    if (found.single.note.path.startsWith('ext/')) {
      fail('$command: ${found.single.note.path} belongs to an extension');
      return null;
    }
    return found.single;
  }

  final page = find(args[1]);
  if (page == null) return 1;
  final PageRequest request;
  if (join) {
    final other = find(args[2]);
    if (other == null) return 1;
    if (other.note.path == page.note.path) {
      fail('$command: a page cannot be joined with itself');
      return 1;
    }
    final backup = NoteBackup(command);
    for (final each in [page, other]) {
      await backup.keep(each.note.path, each.source);
    }
    tell('Backup: ${backup.folder.path}');
    request = PageRequest.join(
      id: page.note.id,
      path: page.note.path,
      removeId: other.note.id,
      removePath: other.note.path,
    );
  } else {
    request = PageRequest.rename(
      id: page.note.id,
      path: page.note.path,
      title: args[2],
    );
  }

  final env = environment ?? Platform.environment;
  Duration wait(String name, Duration usual) =>
      switch (int.tryParse(env[name] ?? '')) {
        final ms? => Duration(milliseconds: ms),
        null => usual,
      };

  final file = await writePageRequest(root, request);
  final stem = file.path.substring(0, file.path.length - '.json'.length);
  final answer = File('$stem.done');

  Future<bool> until(Duration limit, Future<bool> Function() done) async {
    final clock = Stopwatch()..start();
    while (!await done()) {
      if (clock.elapsed >= limit) return false;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return true;
  }

  // The app claims a request by renaming its file.
  if (!await until(
    wait('ANTHORUM_PAGE_CLAIM_MS', const Duration(seconds: 20)),
    () async => !await file.exists(),
  )) {
    if (later) {
      tell(
        'Anthorum is not open on this vault. It does this when it next opens '
        'the vault. If it can\'t, the next rename-page or join-pages says so.',
      );
      return 0;
    }
    try {
      await file.delete();
      fail('$command: Anthorum is not open on this vault; nothing changed');
      return 1;
    } on PathNotFoundException {
      // Claimed just now.
    }
  }
  if (!await until(
    wait('ANTHORUM_PAGE_ANSWER_MS', const Duration(minutes: 10)),
    answer.exists,
  )) {
    fail('$command: Anthorum is still working on it');
    return pageStillWorking;
  }
  final said = parsePageAnswer(await answer.readAsString());
  await answer.delete();
  if (!said.ok) {
    fail('$command: ${said.message}');
    return 1;
  }
  tell(said.path ?? said.message);
  return 0;
}
