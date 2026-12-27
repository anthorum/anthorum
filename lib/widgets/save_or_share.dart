import 'dart:async';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/desktop.dart';

/// Computer: a save dialog (the macOS share sheet has no "save to file"), then
/// Share on the message for AirDrop, Mail, Messages or Telegram. Phone: the
/// share sheet, which has Save to Files and every app.
Future<void> saveOrShareFile(
  BuildContext context,
  String filename,
  Uint8List bytes, {
  required String mimeType,
  String? subject,
}) async {
  Future<void> share(BuildContext from) =>
      shareFile(from, filename, bytes, mimeType: mimeType, subject: subject);
  if (!isDesktopPlatform) {
    return share(context);
  }
  final saved = await FilePicker.saveFile(
    fileName: filename,
    bytes: bytes,
    mimeType: mimeType,
    allowedExtensions: [filename.split('.').last],
    type: FileType.custom,
  );
  if (!context.mounted) return;
  // The message can outlive the screen that made the file.
  final app = Navigator.of(context, rootNavigator: true).context;
  showSnack(
    context,
    saved == null ? 'Not saved' : 'Saved $filename',
    action: Platform.isLinux
        ? null
        : SnackBarAction(
            label: 'Share',
            onPressed: () {
              final from = context.mounted ? context : app;
              unawaited(
                guarded(from, 'share $filename', () async {
                  await share(from);
                  return true;
                }),
              );
            },
          ),
    persist: false,
  );
}

/// Opens the share sheet for a file that is only in memory; a save dialog on
/// Linux, which shares no files.
Future<void> shareFile(
  BuildContext context,
  String filename,
  Uint8List bytes, {
  required String mimeType,
  String? subject,
}) async {
  if (Platform.isLinux) {
    return saveOrShareFile(
      context,
      filename,
      bytes,
      mimeType: mimeType,
      subject: subject,
    );
  }
  final box = context.findRenderObject() as RenderBox?;
  await SharePlus.instance.share(
    ShareParams(
      files: [
        XFile.fromData(
          bytes,
          mimeType: mimeType,
          name: filename,
          length: bytes.length,
        ),
      ],
      fileNameOverrides: [filename],
      subject: subject,
      sharePositionOrigin: box == null
          ? null
          : box.localToGlobal(Offset.zero) & box.size,
    ),
  );
}
