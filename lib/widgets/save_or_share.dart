import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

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
  Future<void> share() =>
      shareFile(context, filename, bytes, mimeType: mimeType, subject: subject);
  if (!isDesktopPlatform) {
    return share();
  }
  final saved = await FilePicker.saveFile(
    fileName: filename,
    bytes: bytes,
    mimeType: mimeType,
    allowedExtensions: [filename.split('.').last],
    type: FileType.custom,
  );
  if (!context.mounted) return;
  showSnack(
    context,
    saved == null ? 'Not saved' : 'Saved $filename',
    action: Platform.isLinux
        ? null
        : SnackBarAction(
            label: 'Share',
            onPressed: () {
              if (context.mounted) share();
            },
          ),
    persist: false,
  );
}

/// Opens the share sheet for a file that is only in memory.
Future<void> shareFile(
  BuildContext context,
  String filename,
  Uint8List bytes, {
  required String mimeType,
  String? subject,
}) async {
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
