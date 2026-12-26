import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum_core/scanner.dart'
    show NoteMetadataDraft, replaceNoteHeader;

import 'audio/audio_note_doc.dart';
import 'error_text.dart';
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
