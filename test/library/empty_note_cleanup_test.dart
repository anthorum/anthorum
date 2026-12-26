import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_core/storage.dart';
import '../support/temp_dir.dart';

/// Fails `readText` for one path, to prove a bad read never authorises a
/// delete.
class _UnreadableStorage extends LocalVaultStorage {
  _UnreadableStorage(super.root);

  final failReadsFor = <String>{};

  @override
  Future<String> readText(String path) async {
    if (failReadsFor.contains(path)) throw const FileSystemException('nope');
    return super.readText(path);
  }
}

/// A single character typed into the Today editor materialises the daily file.
/// Removing that character used to fail forever: `saveNote` refused the write,
/// so a 2-byte file stayed on disk that nothing could clean up, and the editor
/// stayed `dirty` — which also disabled idle maintenance and the midnight
/// rollover. One keystroke, permanently.
void main() {
  late _UnreadableStorage storage;
  late Vault vault;

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('anthorum_empty_note_');
    addTearDown(() => deleteTempDir(dir));
    storage = _UnreadableStorage(dir);
    vault = Vault.withStorage(storage);
  });

  const stray = 'daily/2026/08/2026-08-20.typ';

  test('emptying a headerless daily cannot erase a capture', () async {
    await storage.writeText(stray, 'x');
    await expectLater(vault.saveNote(stray, ''), throwsArgumentError);
    expect(await storage.readText(stray), 'x');
  });

  test('failed daily snapshot leaves the original capture untouched', () async {
    const original =
        r'\- 08:06 '
        '\n';
    await storage.writeText(stray, original);
    await storage.writeText('.anthorum/undo', 'blocks the snapshot directory');
    await expectLater(
      vault.saveNote(stray, '${emptyDailyTemplate(stray)}$original'),
      throwsA(isA<FileSystemException>()),
    );
    expect(await storage.readText(stray), original);
  });

  test('emptying headerless non-daily prose preserves the file', () async {
    const path = 'notes/a.typ';
    await storage.writeText(path, 'Something worth keeping.');
    await expectLater(vault.saveNote(path, ''), throwsArgumentError);
    expect(await storage.readText(path), 'Something worth keeping.');
  });

  test('emptying an untouched starter daily removes it', () async {
    final path = await vault.todayNote(DateTime.utc(2026, 8, 20));
    final starter = await vault.readText(path);
    await storage.writeText(path, starter);
    expect(isPristineStarterNote(path, starter), isTrue);

    await vault.saveNote(path, '   \n');
    expect(await storage.exists(path), isFalse);
  });

  test('a real note still refuses to be blanked', () async {
    const path = 'notes/real.typ';
    await storage.writeText(
      path,
      '#import "/_system/tylog.typ" as tylog\n'
      '#show: tylog.note.with(id: "real", title: "Real")\n\n'
      '= Real\n\nSomething worth keeping.\n',
    );
    await expectLater(
      () => vault.saveNote(path, ''),
      throwsA(isA<ArgumentError>()),
    );
    expect(await storage.exists(path), isTrue);
  });

  test('saving an empty buffer never creates a file', () async {
    await vault.saveNote('daily/2026/08/2026-08-21.typ', '');
    expect(await storage.exists('daily/2026/08/2026-08-21.typ'), isFalse);
  });

  test(
    'an unreadable note is never deleted on the strength of a bad read',
    () async {
      const path = 'notes/unreadable.typ';
      await storage.writeText(path, 'x');
      storage.failReadsFor.add(path);
      await expectLater(
        () => vault.saveNote(path, ''),
        throwsA(isA<ArgumentError>()),
      );
      expect(await storage.exists(path), isTrue);
    },
  );

  test('a tylog call is never saved without the import it needs', () async {
    // The exact file this came from, found on the A24: two lines of Russian and
    // a #tylog.ref-note, no import. `unknown variable: tylog` — the note has
    // not compiled since it was written, and every reader fell back to source
    // parsing without saying so. Reachable in three ordinary steps: empty the
    // starter daily (which deletes it), type a plain line, pick a note from the
    // link autocomplete.
    const path = 'daily/2026/08/2026-08-20.typ';
    await vault.saveNote(
      path,
      'сегодня репетировали с Флор\n#tylog.ref-note("Флор")[Флор]\n',
    );

    final saved = await storage.readText(path);
    expect(saved, startsWith('#import "/_system/tylog.typ" as tylog'));
    expect(saved, contains('#tylog.ref-note("Флор")[Флор]'));
    expect(saved, contains('сегодня репетировали с Флор'));
  });

  test('and it is added once, not on every save', () async {
    const path = 'notes/a.typ';
    await vault.saveNote(path, '#tylog.ref-note("x")[X]\n');
    final once = await storage.readText(path);
    await vault.saveNote(path, once);
    expect(await storage.readText(path), once);
  });

  test('plain daily prose receives its template without losing text', () async {
    const path = 'daily/2026/08/2026-08-21.typ';
    await vault.saveNote(path, 'просто заметка\n');
    expect(
      await storage.readText(path),
      '${emptyDailyTemplate(path)}просто заметка\n',
    );
  });

  test('a non-.typ file is untouched by the rule', () async {
    const path = 'assets/notes.txt';
    await storage.writeText(path, 'x');
    await vault.saveNote(path, '');
    expect(await storage.exists(path), isTrue);
    expect(await storage.readText(path), '');
  });
}
