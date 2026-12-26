// The seed vault is what the test roles press through on a phone
// (test/personas/seed/README.md). A list with nothing in it is never tested,
// so each kind of content needs an example the app can read.
import 'dart:io';

import 'package:anthorum/review_queue.dart';
import 'package:anthorum/screenshot_events.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/scanner.dart';
import 'package:anthorum_core/storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

void main() {
  test('the seed vault has readable content of every listed kind', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_seed_');
    addTearDown(() => deleteTempDir(root));
    const seed = 'test/personas/seed';
    for (final file in Directory(
      seed,
    ).listSync(recursive: true).whereType<File>()) {
      final copy = File(
        '${root.path}/${file.path.replaceAll(r'\', '/').substring(seed.length + 1)}',
      );
      await copy.parent.create(recursive: true);
      await file.copy(copy.path);
    }
    final storage = LocalVaultStorage(root);
    final index = await scanVaultStorage(storage);
    List<NoteRef> kind(String kind) => [
      for (final note in index.notes)
        if (note.kind == kind) note,
    ];

    expect(kind('screenshot').length, greaterThanOrEqualTo(3));
    expect(
      kind('screenshot').map((n) => n.properties['status']).toSet(),
      containsAll(['inbox', 'kept', 'archived']),
    );
    expect(kind('audio').length, greaterThanOrEqualTo(2));
    for (final note in kind('screenshot')) {
      // Any other id shows no picture (ScreenshotThumbnail).
      expect(note.id, matches(RegExp(r'^shot-[a-f0-9]{16}$')));
      final picture = 'assets/${note.path.replaceFirst('.typ', '.webp')}';
      expect(await storage.exists(picture), isTrue, reason: picture);
    }
    for (final note in kind('audio')) {
      final sound = note.attachments.single.path;
      expect(await storage.exists(sound), isTrue, reason: sound);
    }

    for (final other in ['project', 'person', 'article', 'daily', 'idea']) {
      expect(kind(other).length, greaterThanOrEqualTo(2), reason: other);
    }
    expect(
      index.tasks.map((t) => t.status).toSet(),
      containsAll(['todo', 'doing', 'done', 'cancelled']),
    );
    // Without the Typst engine every note reports metadata-fallback.
    expect([
      for (final problem in index.problems)
        if (problem.code != 'metadata-fallback') problem.toJson(),
    ], isEmpty);

    // One event the computer already added, one suggestion still open.
    final event = kind('event').single;
    expect(event.properties[kEventFoundOn], isNotNull);
    final open = await loadAudioProposals(storage, const []);
    expect(open.single.source, 'screenshot');
    expect(index.notesByPath[open.single.note], isNotNull);
  });
}
