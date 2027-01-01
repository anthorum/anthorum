import 'package:material_ui/material_ui.dart';

import 'dialogs.dart';

// Every "are you sure?" before a removal lives here, so the wording stays one
// pattern and each ask has its FigCraft frame
// (test/design/remove_asks_frames_test.dart). The rule (docs/design-system.md
// → Removing): a removal that can be put back exactly happens at once and
// offers Undo (`showUndoSnack`); one that can't asks first, here.

/// Unpairing can't be undone: the device has to pair again.
Future<bool> confirmRemoveDevice(
  BuildContext context,
  String name,
  List<String> synced,
) => showConfirmDialog(
  context,
  title: 'Remove $name?',
  message:
      'Stops syncing ${synced.join(', ')} with it. '
      'To sync again, pair it again.',
  confirmLabel: 'Remove',
  destructive: true,
);

/// A local AI server: its tasks fall back to their defaults.
Future<bool> confirmDeleteServer(BuildContext context) => showConfirmDialog(
  context,
  title: 'Delete server?',
  message: 'Tasks using this server will return to their defaults.',
  confirmLabel: 'Delete',
  destructive: true,
);

/// How long a deleted page can be put back; null for one that can't.
String _kept(int? days) => days == null
    ? 'There is no recovery.'
    : 'It stays in Recently deleted for $days days.';

/// A page: says how many pages link to it, since those links stop working.
Future<bool> confirmDeletePage(
  BuildContext context,
  String title, {
  int linking = 0,
  int? keptDays,
}) => showConfirmDialog(
  context,
  title: 'Delete page?',
  message: [
    '"$title" will be removed from the box.',
    if (linking > 0)
      '$linking ${linking == 1 ? 'page links' : 'pages link'} to it; '
          'those links will no longer open anything.',
    _kept(keptDays),
  ].join(' '),
  confirmLabel: 'Delete',
  destructive: true,
);

/// A whole trip, project or book: names it and the place, and counts what
/// goes. Undo brings it back, so nothing has to be typed.
Future<bool> confirmDeleteThing(
  BuildContext context,
  String title, {
  required String place,
  required int pages,
  required int pictures,
  int files = 0,
  int stay = 0,
  int linking = 0,
}) {
  String n(int count, String one) => '$count $one${count == 1 ? '' : 's'}';
  return showConfirmDialog(
    context,
    title: 'Delete "$title"?',
    message: [
      '${[n(pages, 'page'), if (pictures > 0) n(pictures, 'picture'), if (files > 0) n(files, 'file')].join(', ')} '
          'will be deleted from "$place" and from devices that share it.',
      if (stay > 0)
        '${n(stay, 'page')} ${stay == 1 ? 'stays: it also belongs' : 'stay: they also belong'} '
            'somewhere else or ${stay == 1 ? 'has its' : 'have their'} own box.',
      if (linking > 0) 'Pages that only link to it stay as they are.',
    ].join(' '),
    confirmLabel: 'Delete',
    destructive: true,
  );
}

/// A library item has no recovery once it is removed from the vault.
Future<bool> confirmDeleteLibraryItem(
  BuildContext context,
  String title, {
  required bool screenshot,
  int? keptDays,
}) => showConfirmDialog(
  context,
  title: 'Delete ${screenshot ? 'screenshot' : title}?',
  message: screenshot
      // Another page or a whiteboard may show the picture.
      ? '"$title" and its picture will be removed from the box. The picture '
            'stays if a page or a whiteboard shows it.'
      : '"$title" will be removed from the box. ${_kept(keptDays)}',
  confirmLabel: 'Delete',
  destructive: true,
);

/// Back during a recording: the sound is nowhere else. [earlierParts] were
/// saved as notes of their own while it ran.
Future<bool> confirmDiscardRecording(
  BuildContext context, {
  bool earlierParts = false,
}) => showConfirmDialog(
  context,
  title: 'Discard recording?',
  message: earlierParts
      ? 'The parts saved so far stay. The sound since the last part is lost.'
      : 'It is not saved yet. The sound is lost.',
  confirmLabel: 'Discard',
  destructive: true,
);

/// Values typed in a table record that could not be saved. Anything but
/// Discard goes back to them.
Future<bool> confirmDiscardRowEdits(
  BuildContext context, {
  bool gone = false,
}) => showConfirmDialog(
  context,
  title: 'Discard your changes?',
  message: gone
      ? 'This record is not in the table any more. Keep editing puts your '
            'changes in a new row.'
      : 'They could not be saved.',
  confirmLabel: 'Discard',
  cancelLabel: 'Keep editing',
  destructive: true,
);

/// A share: live devices stop getting it; files already sent can't be called
/// back, so the ask says so.
Future<bool> confirmRemoveShare(
  BuildContext context,
  String name, {
  int liveDevices = 0,
}) => showConfirmDialog(
  context,
  title: 'Remove $name?',
  message: [
    if (liveDevices == 1) 'The device on live updates stops getting it.',
    if (liveDevices > 1)
      'The $liveDevices devices on live updates stop getting it.',
    'Files already sent stay with the people who have them.',
  ].join(' '),
  confirmLabel: 'Remove',
  destructive: true,
);

/// One device on a share's live updates: the others keep it.
Future<bool> confirmRemoveShareDevice(BuildContext context, String name) =>
    showConfirmDialog(
      context,
      title: 'Remove $name?',
      message:
          'It gets no more updates and can send nothing. Pages it already '
          'has stay there. To add it again, make a new code.',
      confirmLabel: 'Remove',
      destructive: true,
    );

/// The last save was refused, by a full disk or a lost folder.
Future<bool> confirmQuitUnsaved(BuildContext context) => showConfirmDialog(
  context,
  title: 'Quit without saving?',
  message:
      'Your last changes could not be saved in the box. They are kept on '
      'this device, and Anthorum writes them the next time it opens.',
  confirmLabel: 'Quit',
);

/// A project from its own vault back to the vault it left: that vault goes.
Future<bool> confirmPutProjectBack(
  BuildContext context,
  String title, {
  required String vault,
  required String place,
}) => showConfirmDialog(
  context,
  title: 'Put $title back?',
  message:
      'Everything in the box $vault, also what you changed there, goes back '
      'to $place. The box $vault then goes to Recently deleted.',
  confirmLabel: 'Put back',
);
