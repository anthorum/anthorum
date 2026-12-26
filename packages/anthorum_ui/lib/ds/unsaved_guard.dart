import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../diagnostics/app_log.dart';
import 'dialogs.dart';

/// The question before typed values are thrown away; true throws them away.
Future<bool> askDiscard(BuildContext context) => showConfirmDialog(
  context,
  title: 'Discard your changes?',
  message: 'They are not saved yet.',
  confirmLabel: 'Discard',
  cancelLabel: 'Keep editing',
  destructive: true,
);

/// What holds typed values until it closes: each is asked to write them before
/// a desktop app quits. Add in `initState`, remove when it goes.
final exitSavers = <Future<void> Function()>{};

/// Writes what is still only on screen. The focused field hands its text over
/// first, which is all a field that writes on focus loss needs.
Future<void> saveBeforeExit() async {
  FocusManager.instance.primaryFocus?.unfocus();
  await Future<void>.microtask(() {});
  for (final save in List.of(exitSavers)) {
    try {
      await save();
    } catch (error, stack) {
      // The others are still written.
      unawaited(AppLog.instance?.record('save on quit', error, stack));
    }
  }
}

/// Keeps a page, dialog or sheet open while it holds something unsaved: Back,
/// the back arrow, Escape and a tap outside save first ([save]) or ask before
/// they throw it away.
///
/// A button that calls `Navigator.pop` closes at once, so Save and Cancel need
/// nothing extra. A drag closes a bottom sheet the same way: open a guarded
/// sheet with `enableDrag: false`.
class UnsavedGuard extends StatefulWidget {
  const UnsavedGuard({
    super.key,
    required this.unsaved,
    required this.child,
    this.save,
    this.ask = askDiscard,
  });

  /// Asked at the moment of closing, so typing needs no rebuild.
  final bool Function() unsaved;

  /// Tried first; true means it is saved and the page may close.
  final Future<bool> Function()? save;

  /// The question; true throws the changes away.
  final Future<bool> Function(BuildContext context) ask;
  final Widget child;

  @override
  State<UnsavedGuard> createState() => _UnsavedGuardState();
}

class _UnsavedGuardState extends State<UnsavedGuard> {
  /// A second Back while the first still saves or asks does nothing.
  var _closing = false;

  Future<void> _close(Object? result) async {
    if (_closing) return;
    _closing = true;
    try {
      final leave =
          !widget.unsaved() ||
          await _saved() ||
          mounted && await widget.ask(context);
      // Something opened over the page while it saved must not be closed.
      if (leave && mounted && (ModalRoute.of(context)?.isCurrent ?? true)) {
        Navigator.of(context).pop(result);
      }
    } finally {
      _closing = false;
    }
  }

  Future<bool> _saved() async {
    try {
      return await widget.save?.call() ?? false;
    } catch (error, stack) {
      // Not saved: ask.
      unawaited(AppLog.instance?.record('save on Back', error, stack));
      return false;
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop: false,
    onPopInvokedWithResult: (didPop, result) {
      if (!didPop) _close(result);
    },
    child: widget.child,
  );
}
