import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'constants.dart';

/// What a [withProgress] dialog shows while the work runs.
class WorkProgress extends ChangeNotifier {
  String _text = '';
  double? _done;

  /// Sets the line under the bar, and with [done] (0 to 1) how full it is.
  void say(String text, {double? done}) {
    _text = text;
    _done = done;
    notifyListeners();
  }
}

/// Runs [work] behind a dialog that Back, Escape and a tap outside cannot
/// close, and closes it when the work ends or fails. An error goes on to the
/// caller, so wrap it in `guarded`:
///
///     guarded(context, 'import the vault', () => withProgress(
///       context, 'Importing vault', (progress) => importVault(progress.say)));
///
/// [onCancel] adds a Cancel button; the work looks for it and ends by itself.
/// It takes away its own dialog only, whatever was opened or closed meanwhile.
Future<T> withProgress<T>(
  BuildContext context,
  String title,
  Future<T> Function(WorkProgress progress) work, {
  VoidCallback? onCancel,
}) async {
  final progress = WorkProgress();
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    context: context,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    barrierDismissible: false,
    builder: (_) =>
        _ProgressDialog(title: title, progress: progress, onCancel: onCancel),
  );
  unawaited(navigator.push(route));
  try {
    // The dialog paints before work that keeps the app busy.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    return await work(progress);
  } finally {
    if (route.isActive) navigator.removeRoute(route);
  }
}

// No frame: progress only: it closes by itself when the work ends
class _ProgressDialog extends StatelessWidget {
  const _ProgressDialog({
    required this.title,
    required this.progress,
    this.onCancel,
  });

  final String title;
  final WorkProgress progress;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: AlertDialog(
      title: Text(title),
      content: ListenableBuilder(
        listenable: progress,
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LinearProgressIndicator(value: progress._done),
            if (progress._text.isNotEmpty) ...[
              const SizedBox(height: kSpace16),
              Text(progress._text),
            ],
          ],
        ),
      ),
      actions: [
        if (onCancel case final cancel?)
          TextButton(
            onPressed: () {
              progress.say('Cancelling…');
              cancel();
            },
            child: const Text('Cancel'),
          ),
      ],
    ),
  );
}
