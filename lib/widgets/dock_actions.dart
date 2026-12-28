import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:material_ui/material_ui.dart';

/// The plus of the editing dock, with a word on it where the dock has room: on
/// a phone one more word would push "More formatting" off the screen.
class AddButton extends StatelessWidget {
  const AddButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    const icon = Icon(Icons.add_circle_outline);
    if (MediaQuery.sizeOf(context).width < kSheetMaxWidth) {
      return IconButton(
        tooltip: 'Add to page',
        onPressed: onPressed,
        icon: icon,
      );
    }
    return Tooltip(
      message: 'Add to page',
      child: TextButton.icon(
        onPressed: onPressed,
        icon: icon,
        label: const Text('Add'),
      ),
    );
  }
}

/// Above the dock while a written line is being edited: one named press makes
/// it a task.
class TaskOffer extends StatelessWidget {
  const TaskOffer({
    super.key,
    required this.controller,
    required this.focus,
    required this.onTaskLine,
    required this.onPressed,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final bool Function() onTaskLine;
  final VoidCallback onPressed;

  bool get _written {
    final at = controller.selection;
    if (!focus.hasFocus || !at.isValid || !at.isCollapsed || onTaskLine()) {
      return false;
    }
    final text = controller.text;
    if (at.start > text.length) return false;
    final start = at.start == 0 ? 0 : text.lastIndexOf('\n', at.start - 1) + 1;
    final end = text.indexOf('\n', at.start);
    return text.substring(start, end < 0 ? text.length : end).trim().isNotEmpty;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([controller, focus]),
    builder: (context, _) => !_written
        ? const SizedBox(width: double.infinity)
        : TextFieldTapRegion(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: kSpace8),
                child: TextButton.icon(
                  key: const Key('make-line-a-task'),
                  onPressed: onPressed,
                  icon: const Icon(Icons.check_box_outlined),
                  label: const Text('Make this a task'),
                ),
              ),
            ),
          ),
  );
}
