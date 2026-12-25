import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart'
    show NoteMetadataDraft, VaultStorage, replaceNoteHeader;
import 'package:crypto/crypto.dart';

import 'controlled_editor.dart' show imageAttachmentSource;
import 'workspace_controller.dart';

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
  if (await storage.exists('screenshots/$id.typ') ||
      (workspace.index?.notes.any((note) => note.id == id) ?? false)) {
    return false;
  }
  final folder =
      'assets/screenshots/${day.substring(0, 4)}/${day.substring(5, 7)}';
  final asset = '$folder/$id.$extension';
  await storage.createDirectory(folder);
  await storage.writeBytes(asset, bytes);
  final path = await workspace.createPage(id, kind: 'screenshot', id: id);
  // A page without its picture would make the next try find it "there already".
  var written = false;
  try {
    written = await workspace.mutateNote(
      path,
      (current) =>
          '${replaceNoteHeader(current, NoteMetadataDraft(id: id, title: title, kind: 'screenshot', date: day, properties: const {'status': 'inbox'}))}'
          '\n${imageAttachmentSource('/$asset', width: 100)}\n',
    );
  } finally {
    if (!written) await storage.delete(path);
  }
  if (!written) throw StateError('The page was not written');
  return true;
}
