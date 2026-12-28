import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart' show GroupSpace;
import 'package:anthorum_core/safe_file_name.dart' show exportFileStem;
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import 'package:anthorum_ui/desktop.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/vault_storage.dart';
import '../group_spaces.dart';

/// Gives a file to another app or saves it: null when it did not leave, empty
/// when an app took it, else where it was saved.
typedef HandOut = Future<String?> Function(String filename, Uint8List bytes);

/// What the other person does with a file they got.
const openOnTheOtherSide =
    'They open Anthorum, then Vaults, then "Open an invitation or a file '
    'someone sent". Anthorum can\'t see when they did, so ask them.';

/// Sends the Invitation or the Changes of [space] and says in plain words
/// where it went and what happens next.
Future<void> sendGroupFileSaying(
  BuildContext context,
  VaultStorage storage,
  GroupSpace space,
  GroupFile file, {
  required String memberId,
  HandOut? handOut,
}) async {
  final what = file == GroupFile.invite ? 'Invitation' : 'Changes';
  final name = '${exportFileStem('${space.name} $what')}.anthorumsync';
  void say(String message) {
    if (context.mounted) {
      showSnack(context, message, duration: const Duration(seconds: 10));
    }
  }

  try {
    await sendGroupFile(
      storage,
      file,
      memberId: memberId,
      share: (bytes) async {
        if (!context.mounted) return false;
        final where = await (handOut ?? _handOut(context))(name, bytes);
        final sent = file == GroupFile.invite ? 'Invitation sent' : null;
        if (where == null) {
          say('$what not sent');
        } else if (where.isEmpty) {
          say('${sent ?? 'Changes sent'}. $openOnTheOtherSide');
        } else {
          say(
            '$what saved in $where. Not sent yet: send them that file by '
            'mail or chat. $openOnTheOtherSide',
          );
        }
        return where != null;
      },
    );
  } catch (error) {
    say(groupProblem('send', error));
  }
}

/// A save dialog on a computer, the share sheet on a phone.
HandOut _handOut(BuildContext context) => (name, bytes) async {
  if (isDesktopTarget()) {
    final saved = await FilePicker.saveFile(
      fileName: name,
      bytes: bytes,
      mimeType: 'application/octet-stream',
      allowedExtensions: const ['anthorumsync'],
      type: FileType.custom,
    );
    if (saved == null) return null;
    // The folder and the name, not the whole line of folders and no ending.
    final parts = [
      for (final part in saved.pathSegments)
        if (part.isNotEmpty) part,
    ];
    final own = parts.last.replaceFirst('.anthorumsync', '');
    return parts.length < 2 ? own : '${parts[parts.length - 2]}, as $own';
  }
  final box = context.findRenderObject() as RenderBox?;
  final result = await SharePlus.instance.share(
    ShareParams(
      files: [
        XFile.fromData(
          bytes,
          mimeType: 'application/octet-stream',
          name: name,
          length: bytes.length,
        ),
      ],
      fileNameOverrides: [name],
      sharePositionOrigin: box == null
          ? null
          : box.localToGlobal(Offset.zero) & box.size,
    ),
  );
  return result.status == ShareResultStatus.success ? '' : null;
};
