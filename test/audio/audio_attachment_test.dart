import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/widgets/audio_sheets.dart';

void main() {
  test('isAudioPath matches the recorder and picker extensions only', () {
    for (final p in ['a.m4a', 'A.MP3', 'x/y.aac', 'z.wav', 'q.opus', 'r.ogg']) {
      expect(isAudioPath(p), isTrue, reason: p);
    }
    for (final p in ['a.pdf', 'a.png', 'm4a', 'a.m4a.txt']) {
      expect(isAudioPath(p), isFalse, reason: p);
    }
  });

  test('inserted audio attachment is scanned back as kind audio', () {
    const request = MagicRequest(
      action: MagicAction.attachment,
      value: '/assets/audio/2026/10/abc.m4a',
      kind: 'audio',
    );
    final edit = applyMagicEdit(
      '',
      const TextSelection.collapsed(offset: 0),
      request,
    );
    final note = scanNote(
      'notes/A.typ',
      '#import "/_system/tylog.typ" as tylog\n'
          '#show: tylog.note.with(id: "a", title: "A")\n\n${edit.text}\n',
    );
    final attachment = note.attachments.single;
    expect(attachment.kind, 'audio');
    expect(attachment.path, 'assets/audio/2026/10/abc.m4a');
  });

  test('an attachment inserted right after a URL keeps the note compiling '
      '(2026-11-12 daily, W45.25)', () async {
    // In a list item the call lands at the caret; glued to a bare URL, Typst's
    // autolink swallowed `#tylog.attachment(` and the whole note failed.
    const source =
        '#import "/_system/tylog.typ" as tylog\n'
        '#show: tylog.note.with(id: "a", title: "A")\n\n'
        '- 23:35 \nSource: X\n https://share.google/KpTDZBJtQN81fHCNX';
    for (final kind in ['audio', 'file']) {
      final edit = applyMagicEdit(
        source,
        const TextSelection.collapsed(offset: source.length),
        MagicRequest(
          action: MagicAction.attachment,
          value: '/assets/audio/2026/11/a.m4a',
          kind: kind,
        ),
      );
      expect(edit.text, contains('KpTDZBJtQN81fHCNX #tylog.attachment('));
      expect(edit.selection.baseOffset, edit.text.length);
      if ((await Process.run('typst', ['--version'])).exitCode != 0) continue;
      final root = await Directory.systemTemp.createTemp('w4525_');
      addTearDown(() => root.delete(recursive: true));
      await Directory('${root.path}/_system').create();
      await File('typst/tylog/lib.typ').copy('${root.path}/_system/tylog.typ');
      await File('${root.path}/a.typ').writeAsString(edit.text);
      final result = await Process.run('typst', [
        'compile',
        '--root',
        root.path,
        '${root.path}/a.typ',
        '${root.path}/a.pdf',
      ]);
      expect(result.exitCode, 0, reason: result.stderr.toString());
    }
  });

  test('the rich editor keeps a space between a URL and an attachment '
      '(W45.25)', () {
    // The list-item path: insertImage falls back to an inline atom there.
    final document = AnthorumDocument.parse(
      '- 23:35\n  Source: X https://share.google/KpTDZBJtQN81fHCNX',
    );
    final end = document.visibleText.length;
    document.insertImage(
      TextRange.collapsed(end),
      '#tylog.attachment("/assets/audio/2026/11/a.m4a", kind: "audio")[a.m4a]',
    );
    expect(
      document.toSource(),
      contains('KpTDZBJtQN81fHCNX #tylog.attachment('),
    );
  });
}
