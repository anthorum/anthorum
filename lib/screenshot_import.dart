import 'dart:convert';
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:anthorum_ui/error_text.dart' show OtherVaultOpen;
import 'package:anthorum_core/anthorum_core.dart'
    show
        NoteMetadataDraft,
        VaultStorage,
        replaceNoteHeader,
        starterNoteSource,
        withAnthorumImport;
import 'package:crypto/crypto.dart';

import 'controlled_editor.dart' show imageAttachmentSource;
import 'write_turns.dart';
import 'workspace_controller.dart';

/// The day a picture was made, from its name (`Screenshot_20270112-101500.png`)
/// or from what the camera wrote in the file; null when neither says it.
DateTime? pictureDate(String name, Uint8List bytes) {
  DateTime? day(RegExpMatch? match) {
    if (match == null) return null;
    final [year, month, date] = [
      for (var i = 1; i <= 3; i++) int.parse(match[i]!),
    ];
    final made = DateTime(year, month, date);
    return made.month == month &&
            made.day == date &&
            !made.isAfter(DateTime.now())
        ? made
        : null;
  }

  return day(
        RegExp(
          r'(?<!\d)(20\d\d)[-_. ]?(\d\d)[-_. ]?(\d\d)(?!\d(?!\d{5}(?!\d)))',
        ).firstMatch(name),
      ) ??
      day(
        RegExp(r'(20\d\d):(\d\d):(\d\d) \d\d:\d\d:\d\d\x00').firstMatch(
          latin1.decode(
            Uint8List.sublistView(bytes, 0, min(bytes.length, 1 << 16)),
          ),
        ),
      );
}

/// Stores one picture as a screenshot: the file under `assets/screenshots/`
/// and a `kind: screenshot` page that shows it. Its id comes from the picture,
/// so the same one again changes nothing and returns false.
Future<bool> saveScreenshot(
  WorkspaceController workspace,
  VaultStorage storage, {
  required Uint8List bytes,
  required String extension,
  required String title,
  required String day,
}) async {
  final id = 'shot-${sha256.convert(bytes).toString().substring(0, 16)}';
  final page = 'screenshots/$id.typ';
  // The app was stopped between making the page and writing the picture into
  // it: only its header is there.
  final unfinished =
      await storage.exists(page) &&
      _onlyHeader(page, id, await storage.readText(page));
  if (!unfinished &&
      (await storage.exists(page) ||
          (workspace.index?.notes.any((note) => note.id == id) ?? false))) {
    return false;
  }
  final folder =
      'assets/screenshots/${day.substring(0, 4)}/${day.substring(5, 7)}';
  final asset = '$folder/$id.$extension';
  await storage.createDirectory(folder);
  await storage.writeBytes(asset, bytes);
  // Another vault was opened meanwhile: its page would show no picture.
  if (!identical(workspace.vault?.storage, storage)) {
    throw const OtherVaultOpen();
  }
  final path = await workspace.createPage(id, kind: 'screenshot', id: id);
  // A page without its picture would make the next try find it "there already".
  var written = false;
  var there = false;
  try {
    written = await workspace.mutateNote(path, (current) {
      // Another import of the same picture made the page meanwhile.
      there = !_onlyHeader(path, id, current);
      if (there) return current;
      return '${replaceNoteHeader(current, NoteMetadataDraft(id: id, title: title, kind: 'screenshot', date: day, properties: const {'status': 'inbox'}))}'
          '\n${imageAttachmentSource('/$asset', width: 100)}\n';
    });
  } finally {
    // Only what this try made: another program may have written on the page.
    if (!written) {
      await inWriteTurn(storage, path, () async {
        if (await storage.exists(path) &&
            _onlyHeader(path, id, await storage.readText(path))) {
          await storage.delete(path);
        }
      });
    }
  }
  if (!written) throw StateError('The page was not written');
  return !there;
}

/// Whether [source] is the page as `createPage` leaves it.
bool _onlyHeader(String page, String id, String source) {
  final starter = starterNoteSource(id: id, title: id, kind: 'screenshot');
  return source == starter || source == withAnthorumImport(page, starter);
}
