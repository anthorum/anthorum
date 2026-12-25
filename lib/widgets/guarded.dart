import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'snack.dart';

/// Runs what a button starts, so that a failure is never silent and never an
/// endless spinner: it is logged and said in plain words ([showError]), also
/// when the page was closed meanwhile. Returns whether [action] succeeded.
///
///     onPressed: () => guarded(context, 'save the note', () => save(note)),
///
/// An [action] that returns `false`, as the vault's writers do when nothing
/// was written, counts as failed. [retry] puts Try again on the message.
Future<bool> guarded(
  BuildContext context,
  String doing,
  FutureOr<Object?> Function() action, {
  VoidCallback? retry,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    if (await action() != false) return true;
    showError(
      messenger,
      doing,
      StateError('Nothing was written'),
      retry: retry,
    );
  } catch (error, stack) {
    showError(messenger, doing, error, stack: stack, retry: retry);
  }
  return false;
}
