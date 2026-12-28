import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart' show UnreadableSettings;
import 'package:material_ui/material_ui.dart';

import '../diagnostics/app_log.dart';
import '../error_text.dart';
import 'constants.dart';
import 'sheet_messages.dart';

/// Shows a simple text [SnackBar] via the nearest [ScaffoldMessenger].
///
/// [duration] overrides the default display time, for messages the user has to
/// act on elsewhere before they disappear.
/// [content] replaces the text, for a message that updates while it shows.
ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showSnack(
  BuildContext context,
  String message, {
  Widget? content,
  SnackBarAction? action,
  Duration? duration,
  // Flutter keeps a snack with an action until dismissed. Here each one goes
  // by itself, as it covers the buttons below it; true keeps it.
  bool persist = false,
  // Floats the snack this far above the bottom edge, clear of a button there.
  double? bottomInset,
}) {
  final messenger = ScaffoldMessenger.of(context);
  final shown = messenger.showSnackBar(
    _snackBar(
      message,
      content: content,
      action: action,
      duration: duration,
      persist: persist,
      bottomInset: bottomInset,
    ),
  );
  _showing[messenger] = (_showing[messenger] ?? 0) + 1;
  unawaited(
    shown.closed.whenComplete(
      () => _showing[messenger] = _showing[messenger]! - 1,
    ),
  );
  return shown;
}

final _showing = Expando<int>();

/// Whether a message of [showSnack] is still to be read. A question put over
/// it would hide it.
bool snackShowing(BuildContext context) =>
    (_showing[ScaffoldMessenger.of(context)] ?? 0) > 0;

/// [showSnack] for work that may outlive its page: take [messenger] with
/// `ScaffoldMessenger.of(context)` before the work starts.
void showSnackOn(ScaffoldMessengerState messenger, String message) {
  if (messenger.mounted) messenger.showSnackBar(_snackBar(message));
}

SnackBar _snackBar(
  String message, {
  Widget? content,
  SnackBarAction? action,
  Duration? duration,
  bool persist = false,
  double? bottomInset,
}) => SnackBar(
  // A message taller than the screen would show off it, unseen.
  content:
      content ?? Text(message, maxLines: 10, overflow: TextOverflow.ellipsis),
  action: action,
  duration: duration ?? const Duration(milliseconds: 4000),
  persist: persist,
  behavior: bottomInset == null ? null : SnackBarBehavior.floating,
  margin: bottomInset == null
      ? null
      : EdgeInsets.fromLTRB(kSpace16, 0, kSpace16, bottomInset),
);

/// Says that [doing] ('save the note') failed, in plain words ([errorText]).
/// The raw [error] goes to the app log and behind the snack's Details button.
/// With [retry] the button is Try again; a damaged settings file gets Start
/// again ([startSettingsAgain]).
///
/// [messenger] is for work that may outlive its page: take it with
/// `ScaffoldMessenger.of(context)` before the work starts.
void showError(
  ScaffoldMessengerState messenger,
  String doing,
  Object error, {
  StackTrace? stack,
  VoidCallback? retry,
}) {
  unawaited(AppLog.instance?.record(doing, error, stack));
  if (!messenger.mounted) return;
  final message = errorText(error, doing: doing);
  // The snack lies inside a page, so its own context finds the navigator, or
  // above an open sheet, which knows it.
  // One message can be drawn twice, and the sheet's copy goes with the sheet.
  final drawn = <BuildContext>[];
  BuildContext page() {
    final inside = drawn.lastWhere((context) => context.mounted);
    return (SheetMessages.navigatorOf(inside) ?? Navigator.of(inside)).context;
  }

  final (label, onPressed) = switch (error) {
    UnreadableSettings(newer: false) => (
      'Start again',
      () => unawaited(startSettingsAgain(page(), error)),
    ),
    _ when retry != null => ('Try again', retry),
    _ => ('Details', () => unawaited(showErrorDetails(page(), message, error))),
  };
  messenger.showSnackBar(
    _snackBar(
      message,
      content: Builder(
        builder: (context) {
          if (!drawn.contains(context)) drawn.add(context);
          return Text(message, maxLines: 10, overflow: TextOverflow.ellipsis);
        },
      ),
      action: SnackBarAction(label: label, onPressed: onPressed),
      duration: const Duration(seconds: 10),
    ),
  );
}

/// The raw [error] under what was [said] about it, to copy into a report.
Future<void> showErrorDetails(
  BuildContext context,
  String said,
  Object error,
// No frame: the Details button of an error message, shows the error text
) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Details'),
    content: SingleChildScrollView(child: SelectableText('$said\n\n$error')),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  ),
);

/// The one Undo after a removal: "Removed Lectures" with an Undo action that
/// calls [onUndo]. Removals follow one rule (docs/design-system.md → Removing):
/// when the thing can be put back exactly, remove it at once and call this;
/// when it can't (files deleted, a pairing or share stopped for another
/// device), ask first with `showConfirmDialog(destructive: true)` instead.
ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showUndoSnack(
  BuildContext context,
  String message,
  VoidCallback onUndo, {
  Duration? duration,
  double? bottomInset,
}) {
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  return showSnack(
    context,
    message,
    action: SnackBarAction(label: 'Undo', onPressed: onUndo),
    duration: duration,
    bottomInset: bottomInset,
  );
}

/// Says that [what] failed, such as "Could not save views". For a damaged
/// settings file it offers the way out, [startSettingsAgain].
void showSettingsError(BuildContext context, String what, Object error) {
  final damaged = error is UnreadableSettings && !error.newer ? error : null;
  // The message can outlive the screen it was shown on.
  final app = Navigator.of(context, rootNavigator: true).context;
  showSnack(
    context,
    damaged == null ? '$what. ${errorCause(error) ?? 'Try again.'}' : '$error',
    duration: damaged == null ? null : const Duration(seconds: 10),
    action: damaged == null
        ? null
        : SnackBarAction(
            label: 'Start again',
            onPressed: () => unawaited(startSettingsAgain(app, damaged)),
          ),
  );
}

/// Keeps the damaged settings file as a copy, so that the next save makes a
/// new one, and says where the copy is.
Future<void> startSettingsAgain(
  BuildContext context,
  UnreadableSettings damaged,
) async {
  String message;
  final messenger = ScaffoldMessenger.of(context);
  try {
    message =
        'Started again. The damaged file is kept as '
        '${await damaged.startAgain()}';
  } catch (error, stack) {
    showError(messenger, 'start again', error, stack: stack);
    return;
  }
  if (context.mounted) showSnack(context, message);
}

/// Tells the user once, after the next frame, that a settings file was
/// unreadable and moved aside (e.g. `VaultRegistry.loadWarning`).
void showLoadWarning(BuildContext context, String? warning) {
  if (warning == null) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (context.mounted) showSnack(context, warning);
  });
}
