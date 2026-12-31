import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/safe_file_name.dart' show safeNoteFileName;
import 'package:anthorum_core/scanner.dart'
    show NoteMetadataDraft, noteHeaderEnd, replaceNoteHeader, scanNote;

import 'audio/audio_note_actions.dart' show audioTypstText;
import 'audio/audio_note_doc.dart';
import 'package:anthorum_ui/error_text.dart';
import 'package:anthorum_core/models.dart';
import 'platform_file_actions.dart';
import 'vault.dart';
import 'workspace_controller.dart';

/// Where one recording goes: its file, and the note beside it.
typedef AudioNotePlace = ({
  String asset,
  String stamp,
  String title,
  String id,
});

AudioNotePlace audioNotePlace(
  DateTime at,
  String extension, {
  bool withMillis = false,
}) {
  final stamp = audioStamp(at, withMillis: withMillis);
  final month = at.month.toString().padLeft(2, '0');
  return (
    asset: 'assets/audio/${at.year}/$month/$stamp.$extension',
    stamp: stamp,
    title: audioTitle(stamp),
    id: 'audio-$stamp',
  );
}

/// Where a recording made in [first] is written: the same vault as it is open
/// now, also after it was closed and opened anew for a later try.
Vault Function() vaultOfTake(WorkspaceController workspace, Vault first) {
  final id = workspace.entry?.id;
  var last = first;
  return () {
    if (id != null && workspace.entry?.id == id) last = workspace.vault!;
    return last;
  };
}

/// Writes the recording and its `kind: audio` note into [opened]; returns the
/// note's path. Throws when any part did not get there. Safe to call again
/// after that: it goes on from what the first try wrote.
Future<String> writeAudioNote(
  WorkspaceController workspace,
  Vault opened,
  AudioNotePlace place, {
  Uint8List? bytes,
  File? source,
  List<int> peaks = const [],
  int? durationMs,
  String? sourceApp,
}) async {
  final storage = opened.storage;
  final (:asset, :stamp, :title, :id) = place;
  void sameVault() {
    if (!identical(workspace.vault, opened)) {
      throw const OtherVaultOpen();
    }
  }

  sameVault();
  // Before the sound: its page could not be written.
  if (workspace.groupReadOnly) {
    throw const ReadsOnlyVault(WorkspaceController.readsOnlyLine);
  }
  // A shared file is copied from disk (natively on Android) so a long call
  // never sits in memory; duration and peaks are filled in on open.
  if (source != null) {
    await importPlatformFile(storage, asset, source);
  } else {
    await storage.writeBytes(asset, bytes!);
  }
  sameVault();
  var path = 'notes/$title.typ';
  final before = await storage.exists(path) ? await storage.readText(path) : '';
  if (audioPathOf(before) == asset) return path;
  // A page of this id without its recording is what a failed try left.
  if (!before.contains('id: "$id"')) {
    path = await workspace.createPage(
      title,
      kind: 'audio',
      id: id,
      exclusive: true,
    );
  }
  final written = await workspace.mutateNote(path, (current) {
    if (audioPathOf(current) == asset) return current;
    final header = replaceNoteHeader(
      current,
      NoteMetadataDraft(
        id: id,
        title: title,
        kind: 'audio',
        properties: {
          'duration_ms': ?durationMs,
          'source_app': ?sourceApp,
          if (peaks.isNotEmpty) 'peaks': encodePeaks(peaks),
        },
      ),
    );
    return header + audioNoteBody(asset, asset.split('/').last);
  });
  if (!written) throw StateError('Its note was not written');
  return path;
}

/// Resolve from disk as well as the index: a just-created page may not be
/// indexed yet. Existing text is never regenerated over the user's edits.
Future<String> createAudioTextPage(
  WorkspaceController workspace,
  NoteRef audio,
  String language,
  List<String> lines,
) async {
  final vault = workspace.vault;
  if (vault == null) throw StateError('No vault is open');
  final id = '${audio.id}-text-$language';
  final existing = workspace.index?.notes
      .where((note) => note.id == id)
      .firstOrNull;
  final knownPath = existing?.path ?? workspace.recentNotePaths[id];
  // The first try may have ended between the page and its text.
  Future<String> fill(String path) async {
    final saved = await workspace.mutateNote(path, (current) {
      final body = current.substring(noteHeaderEnd(current) ?? 0).trim();
      if (body.isNotEmpty && !RegExp(r'^= .*$').hasMatch(body)) return current;
      return '${current.trimRight()}\n\n'
          'From: #$helperName.ref-note(${jsonEncode(audio.id)})[${audioTypstText(audio.title)}]\n\n'
          '${lines.map((line) => '- ${audioTypstText(line)}').join('\n')}\n';
    });
    if (!saved) throw StateError('Could not save text page');
    return path;
  }

  if (knownPath != null && await vault.storage.exists(knownPath)) {
    return fill(knownPath);
  }
  final wanted = '${audio.title} (${language.toUpperCase()})';
  var title = wanted;
  for (var n = 2; ; n++) {
    final path = 'notes/${safeNoteFileName(title.trim())}.typ';
    if (!await vault.storage.exists(path)) break;
    final there = scanNote(path, await vault.storage.readText(path));
    if (there.id == id) return fill(path);
    title = '$wanted $n'; // a page of the person's own has this name
  }
  if (workspace.vault != vault) throw StateError('Vault changed');
  // Exclusive: a page whose name differs only in capitals is not this one.
  return fill(
    await workspace.createPage(title, kind: 'text', id: id, exclusive: true),
  );
}
