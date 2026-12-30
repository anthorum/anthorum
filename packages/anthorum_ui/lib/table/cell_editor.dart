import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/table.dart';

import '../ds/constants.dart';
import '../ds/property_field.dart';

const _kMinEditorWidth = 240.0;

/// Edits [source], the Typst source of one cell, in a dialog. [submit] receives the typed
/// text and returns null when it was saved or the reason it was refused (the dialog then
/// stays open). Completes with true when the cell was saved, false when cancelled.
Future<bool> editRichCell(
  BuildContext context, {
  required String source,
  required Future<String?> Function(String text) submit,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _RichCellDialog(source: source, submit: submit),
    ) ??
    false;

// Frame: db_typst_rich_cell
class _RichCellDialog extends StatefulWidget {
  const _RichCellDialog({required this.source, required this.submit});

  final String source;
  final Future<String?> Function(String text) submit;

  @override
  State<_RichCellDialog> createState() => _RichCellDialogState();
}

class _RichCellDialogState extends State<_RichCellDialog> {
  late final _controller = TextEditingController(text: widget.source);
  String? _reason;
  bool _pending = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _pending = true);
    final reason = await widget.submit(_controller.text);
    if (!mounted) return;
    if (reason == null) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _pending = false;
        _reason = reason;
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Edit as Typst'),
    content: TextField(
      key: const Key('rich-cell-field'),
      controller: _controller,
      autofocus: true,
      minLines: 3,
      maxLines: null,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        fontFamily: kMonoFontFamily,
        fontFamilyFallback: kMonoFontFallback,
      ),
      decoration: InputDecoration(
        border: kFieldBorder,
        labelText: 'Typst source',
        helperText: 'Typst text, saved exactly as typed.',
        errorText: _reason,
        errorMaxLines: 3,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _pending ? null : _save,
        child: const Text('Save'),
      ),
    ],
  );
}

/// Edits one grid cell where it is. Returns the new text, or null when
/// nothing changes. [cell] is the cell's rectangle in global coordinates;
/// [columnValues] is that column's values when the table spells them freely.
Future<String?> editCellInPlace(
  BuildContext context, {
  required Rect cell,
  required TableColumn column,
  required String value,
  Iterable<String>? columnValues,
}) async {
  switch (column.type) {
    case ColumnType.select || ColumnType.multiSelect:
      final overlay =
          Overlay.of(context).context.findRenderObject()! as RenderBox;
      final picked = await pickSelectOption(
        context,
        column,
        RelativeRect.fromRect(
          overlay.globalToLocal(cell.topLeft) & cell.size,
          Offset.zero & overlay.size,
        ),
      );
      return picked == null ? null : selectedValue(column, value, picked);
    case ColumnType.date when splitMultiSelect(value).length < 2:
      return pickDateValue(context, value, columnValues: columnValues);
    case ColumnType.checkbox:
      final on = const {'true', 'yes'}.contains(value.trim().toLowerCase());
      return toggledCheckbox(value, !on, columnValues: columnValues);
    case ColumnType.entity:
      return null;
    case ColumnType.date ||
        ColumnType.text ||
        ColumnType.relation ||
        ColumnType.number ||
        ColumnType.url ||
        ColumnType.email:
      // The route fills its navigator, which need not start at the window's
      // corner.
      final navigator = Navigator.of(context);
      final area = navigator.context.findRenderObject()! as RenderBox;
      return navigator.push<String>(
        PageRouteBuilder<String>(
          opaque: false,
          barrierColor: const Color(0x00000000),
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
          pageBuilder: (_, _, _) => _TextEditor(
            cell: area.globalToLocal(cell.topLeft) & cell.size,
            bounds: area.size,
            column: column,
            value: value,
          ),
        ),
      );
  }
}

// Surface: tables
class _TextEditor extends StatefulWidget {
  const _TextEditor({
    required this.cell,
    required this.bounds,
    required this.column,
    required this.value,
  });

  final Rect cell;

  /// The size of the area the route fills; the box stays inside it.
  final Size bounds;
  final TableColumn column;
  final String value;

  @override
  State<_TextEditor> createState() => _TextEditorState();
}

class _TextEditorState extends State<_TextEditor> {
  late final _controller = TextEditingController(text: widget.value)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.value.length,
    );
  bool _closed = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _close(String? result) {
    if (_closed) return;
    _closed = true;
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final screen = widget.bounds;
    final width = widget.cell.width < _kMinEditorWidth
        ? _kMinEditorWidth
        : widget.cell.width;
    final left =
        (widget.cell.left + width > screen.width
                ? screen.width - width
                : widget.cell.left)
            .clamp(0.0, double.infinity);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => _close(null),
      },
      child: Stack(
        children: [
          Positioned.fill(
            child: Semantics(
              label: 'Done',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _close(_controller.text),
              ),
            ),
          ),
          Positioned(
            left: left,
            top: widget.cell.top,
            width: width,
            height: widget.cell.height,
            child: Material(
              color: scheme.surfaceContainerHigh,
              elevation: kElevation2,
              borderRadius: BorderRadius.circular(kRadiusSmall),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Semantics(
                  label: widget.column.title,
                  child: TextField(
                    key: const Key('cell-edit'),
                    controller: _controller,
                    autofocus: true,
                    // The cell's own text size, so the text does not jump.
                    style: Theme.of(context).textTheme.bodyMedium,
                    keyboardType: switch (widget.column.type) {
                      ColumnType.number =>
                        const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        ),
                      ColumnType.email => TextInputType.emailAddress,
                      ColumnType.url => TextInputType.url,
                      _ => TextInputType.text,
                    },
                    // A field of one line would glue the lines of its text together.
                    maxLines: widget.value.contains('\n') ? null : 1,
                    textInputAction: TextInputAction.done,
                    decoration: const InputDecoration(
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: kSpace12,
                      ),
                    ),
                    onSubmitted: _close,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
