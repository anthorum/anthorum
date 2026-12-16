part of '../app_mobile.dart';

/// Offers to make a task of a line that names a deadline in plain words
/// ("Essay on Bauhaus due tomorrow"), so a task with a date needs no syntax
/// (persona night N-003). One offer per line text and page; nothing changes
/// until the person taps "Make task".
extension _DueOfferFlow on _HomeScreenState {
  void _scheduleDueOffer() {
    _dueOfferTimer?.cancel();
    if (mode != 'normal' || vault == null) return;
    _dueOfferTimer = Timer(const Duration(milliseconds: 1200), _offerDueTask);
  }

  /// The editor line around the caret and the line before it (the one just
  /// finished with Enter); the last lines when the caret is not placed.
  List<String> _caretLines() {
    final text = richController.text;
    final selection = richController.selection;
    final caret = selection.isValid
        ? selection.extentOffset.clamp(0, text.length)
        : text.length;
    final start = caret == 0 ? 0 : text.lastIndexOf('\n', caret - 1) + 1;
    final end = text.indexOf('\n', caret);
    final current = text.substring(start, end < 0 ? text.length : end);
    if (start == 0) return [current];
    final before = text.lastIndexOf('\n', start - 2) + 1;
    return [current, text.substring(before, start - 1)];
  }

  void _offerDueTask() {
    if (!mounted || mode != 'normal') return;
    final path = note;
    if (path == null || richController.currentTaskBlockId != null) return;
    final now = DateTime.now();
    String? line;
    DueLine? due;
    for (final candidate in _caretLines()) {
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
    final allocate = richController.nextTaskId;
    if (allocate == null || note != path) return;
    try {
      final id = await allocate(due.text);
      if (!mounted || note != path) return;
      final source = richController.document.toSource();
      final updated = replaceLineWithTask(source, line, due, id);
      if (updated == null) {
        showSnack(context, 'That line has changed. Nothing was made.');
        return;
      }
      richController.loadSource(updated);
      _acceptRichSource(updated);
      _rebuild(() {});
    } catch (error) {
      if (mounted) showSnack(context, 'Could not make the task: $error');
    }
  }
}
