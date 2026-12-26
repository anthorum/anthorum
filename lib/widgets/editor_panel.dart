import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';

class Editor extends StatefulWidget {
  const Editor({
    super.key,
    required this.controller,
    required this.onChanged,
    this.monospace = false,
    this.readOnly = false,
    this.onInsert,
  });

  final TextEditingController controller;
  final VoidCallback onChanged;
  final bool monospace;
  final bool readOnly;

  /// Opens "Add to note", first in the row of signs as in the note editor.
  final VoidCallback? onInsert;

  @override
  State<Editor> createState() => EditorState();
}

class EditorState extends State<Editor> {
  final focusNode = FocusNode();

  void requestFocus() => focusNode.requestFocus();

  @override
  void dispose() {
    focusNode.dispose();
    super.dispose();
  }

  void _replace(String before, String after) {
    final controller = widget.controller;
    final selection = controller.selection;
    final start = selection.isValid ? selection.start : controller.text.length;
    final end = selection.isValid ? selection.end : controller.text.length;
    final selected = controller.text.substring(start, end);
    controller.value = controller.value.copyWith(
      text: controller.text.replaceRange(start, end, '$before$selected$after'),
      selection: TextSelection.collapsed(
        offset: start + before.length + selected.length,
      ),
      composing: TextRange.empty,
    );
    widget.onChanged();
    focusNode.requestFocus();
  }

  void _linePrefix(String prefix) {
    final controller = widget.controller;
    final selection = controller.selection;
    final cursor = selection.isValid ? selection.start : controller.text.length;
    final lineStart = cursor == 0
        ? 0
        : controller.text.lastIndexOf('\n', cursor - 1) + 1;
    controller.value = controller.value.copyWith(
      text: controller.text.replaceRange(lineStart, lineStart, prefix),
      selection: TextSelection.collapsed(offset: cursor + prefix.length),
      composing: TextRange.empty,
    );
    widget.onChanged();
    focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: Semantics(
          label: 'Page source',
          child: TextField(
            readOnly: widget.readOnly,
            controller: widget.controller,
            focusNode: focusNode,
            expands: true,
            maxLines: null,
            minLines: null,
            textAlignVertical: TextAlignVertical.top,
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
              height: 1.45,
              fontFamily: widget.monospace ? kMonoFontFamily : null,
              fontFamilyFallback: widget.monospace ? kMonoFontFallback : null,
            ),
            decoration: const InputDecoration(
              contentPadding: EdgeInsets.all(kEditorInset),
            ),
            onChanged: (_) => widget.onChanged(),
          ),
        ),
      ),
      ListenableBuilder(
        listenable: focusNode,
        // AnimatedSize slides the dock open/closed instead of snapping the
        // text field by 48px on every focus change. It stays in flow on
        // purpose: overlaying would cover the last line of text.
        builder: (context, _) => AnimatedSize(
          duration: kMotionDock,
          curve: kEasingStandardDecelerate,
          alignment: Alignment.topCenter,
          child: focusNode.hasFocus && !widget.readOnly
              ? SafeArea(
                  top: false,
                  child: SizedBox(
                    height: 48,
                    child: Row(
                      children: [
                        if (widget.onInsert case final onInsert?)
                          IconButton(
                            tooltip: 'Add to page',
                            onPressed: onInsert,
                            icon: const Icon(Icons.add_circle_outline),
                          ),
                        Expanded(
                          child: ListView(
                            padding: const EdgeInsets.symmetric(
                              horizontal: kSpace8,
                            ),
                            scrollDirection: Axis.horizontal,
                            children: [
                              _DockButton(
                                '=',
                                'Heading',
                                () => _linePrefix('= '),
                              ),
                              _DockButton(
                                '*',
                                'Bold',
                                () => _replace('*', '*'),
                              ),
                              _DockButton(
                                '_',
                                'Emphasis',
                                () => _replace('_', '_'),
                              ),
                              _DockButton(
                                r'$',
                                'Math',
                                () => _replace(r'$', r'$'),
                              ),
                              _DockButton(
                                '#',
                                'Function or tag',
                                () => _replace('#', ''),
                              ),
                              _DockButton(
                                '+',
                                'New block',
                                () => _replace('\n- ', ''),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : const SizedBox(width: double.infinity, height: 0),
        ),
      ),
    ],
  );
}

class _DockButton extends StatelessWidget {
  const _DockButton(this.label, this.tooltip, this.onPressed);

  final String label;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 2),
    child: IconButton.outlined(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Text(label),
    ),
  );
}
