import 'package:material_ui/material_ui.dart';

import 'constants.dart';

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
  return ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      // A message taller than the screen would show off it, unseen.
      content:
          content ??
          Text(message, maxLines: 10, overflow: TextOverflow.ellipsis),
      action: action,
      duration: duration ?? const Duration(milliseconds: 4000),
      persist: persist,
      behavior: bottomInset == null ? null : SnackBarBehavior.floating,
      margin: bottomInset == null
          ? null
          : EdgeInsets.fromLTRB(kSpace16, 0, kSpace16, bottomInset),
    ),
  );
}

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

/// Tells the user once, after the next frame, that a settings file was
/// unreadable and moved aside (e.g. `VaultRegistry.loadWarning`).
void showLoadWarning(BuildContext context, String? warning) {
  if (warning == null) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (context.mounted) showSnack(context, warning);
  });
}
