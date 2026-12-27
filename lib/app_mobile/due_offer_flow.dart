import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/snack.dart';
import '../due_phrase.dart';
import '../rich_editor.dart';
import 'home_flow.dart';

/// What [DueOfferFlow] needs from the home screen besides [HomeHost].
abstract interface class DueOfferHost implements HomeHost {
  void acceptRichSource(String source);

  String get mode;

  AnthorumEditingController get richController;
}

/// Offers to make a task of a line that names a deadline in plain words
/// ("Essay on Bauhaus due tomorrow"), so a task with a date needs no syntax
/// (persona night N-003). One offer per line text and page; nothing changes
/// until the person taps "Make task".
class DueOfferFlow extends HomeFlow<DueOfferHost> {
  DueOfferFlow(super.home);

  Timer? dueOfferTimer;

  final _dueOffered = <String>{};

  void scheduleDueOffer() {
    dueOfferTimer?.cancel();
    if (home.mode != 'normal' || vault == null) return;
    dueOfferTimer = Timer(const Duration(milliseconds: 1200), _offerDueTask);
  }

  void _offerDueTask() {
    if (!mounted || home.mode != 'normal') return;
    final path = note;
    if (path == null || home.richController.currentTaskBlockId != null) return;
    final now = DateTime.now();
    String? line;
    DueLine? due;
    final selection = home.richController.selection;
    for (final candidate in caretLines(
      home.richController.text,
      selection.isValid ? selection.extentOffset : null,
    )) {
      due = findDueLine(candidate, now);
      if (due != null) {
        line = candidate;
        break;
      }
    }
    if (due == null ||
        line == null ||
        !_dueOffered.add('$path\n${due.text}\n${due.due}')) {
      return;
    }
    showSnack(
      context,
      'Make "${due.text}" a task due ${due.phrase.toLowerCase()}?',
      duration: const Duration(seconds: 8),
      action: SnackBarAction(
        label: 'Make task',
        onPressed: () => unawaited(_makeDueTask(path, line!, due!)),
      ),
    );
  }

  Future<void> _makeDueTask(String path, String line, DueLine due) async {
    final allocate = home.richController.nextTaskId;
    if (allocate == null || note != path) {
      showSnack(context, 'That page is no longer open. Nothing was made.');
      return;
    }
    try {
      final id = await allocate(due.text);
      if (!context.mounted) return;
      if (note != path) {
        showSnack(context, 'That page is no longer open. Nothing was made.');
        return;
      }
      final source = home.richController.document.toSource();
      final updated = replaceLineWithTask(source, line, due, id);
      if (updated == null) {
        showSnack(context, 'That line has changed. Nothing was made.');
        return;
      }
      home.richController.loadSource(updated);
      home.acceptRichSource(updated);
      rebuild(() {});
    } catch (error, stack) {
      if (!context.mounted) return;
      showError(
        ScaffoldMessenger.of(context),
        'make the task',
        error,
        stack: stack,
      );
    }
  }
}
