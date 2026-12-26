import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/dialogs.dart';

// Questions a computer asks before it sends screenshots or runs scripts. Each
// has its FigCraft frame (test/design/screenshot_asks_frames_test.dart).

/// Before this computer's screenshots go to Nextcloud. [sentBefore]: an older
/// version sent them here without asking.
Future<bool?> askSendScreenshots(
  BuildContext context, {
  required bool sentBefore,
}) => askYesOrNo(
  context,
  title: 'Send screenshots?',
  message:
      'Each new screenshot from this computer goes to '
      'InstantUpload/Screenshots on your Nextcloud, where it is read into a '
      'page. ${sentBefore ? 'Until now this happened without asking. ' : ''}'
      'You can change this in Settings > AI > Screenshots.',
  confirmLabel: 'Send',
  cancelLabel: 'Don\'t send',
  barrierDismissible: false,
);

/// Before new or changed scripts in [folder] run on this computer.
Future<bool?> askRunScreenshotScripts(BuildContext context, String folder) =>
    askYesOrNo(
      context,
      title: 'Run the screenshot scripts?',
      message:
          'The scripts in $folder are new or were changed. They can read and '
          'change all your files. Run them only if you put them there.',
      confirmLabel: 'Run',
      cancelLabel: 'Don\'t run',
      barrierDismissible: false,
    );
