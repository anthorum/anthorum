import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../live/live_text.dart' show editedValue, mergedText, movedValue;
import 'package:anthorum_ui/ds/constants.dart';

/// Plain-note editor that keeps only visible rows in the render tree.
///
/// The controllers are cheap model state; the lazy sliver list is the important
/// part: long notes no longer create one RenderEditable for the whole document.
class VirtualPlainEditor extends StatefulWidget {
  const VirtualPlainEditor({
    super.key,
    required this.source,
    required this.onChanged,
    this.onHistoryChanged,
    this.readOnly = false,
    this.hintText,
    this.pageScroll,
    this.above,
    this.below = const [],
  });

  /// Shown while the whole note is empty.
  final String? hintText;

  /// The note as the first part of a longer page: [above] and the [below]
  /// slivers scroll with it, driven by [pageScroll].
  final ScrollController? pageScroll;
  final Widget? above;
  final List<Widget> below;

  final String source;
  final ValueChanged<String> onChanged;
  final VoidCallback? onHistoryChanged;
  final bool readOnly;

  @override
  State<VirtualPlainEditor> createState() => VirtualPlainEditorState();
}

class VirtualPlainEditorState extends State<VirtualPlainEditor> {
  final _scrollController = ScrollController();
  static const _undoSize = 10 * 1000 * 1000;
  Timer? _emitTimer;
  bool _emitPending = false;
  final _undo = <String>[];
  final _redo = <String>[];
  late List<TextEditingController> _controllers;
  late String _source;

  /// The line the keyboard is on, or was on last.
  TextEditingController? _active;

  @override
  void initState() {
    super.initState();
    _source = widget.source;
    _controllers = _makeControllers(_source);
  }

  List<TextEditingController> _makeControllers(String source) => [
    for (final line in source.split('\n')) TextEditingController(text: line),
  ];

  void _replaceControllers(String source) {
    final old = _controllers;
    _controllers = _makeControllers(source);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final controller in old) {
        controller.dispose();
      }
    });
  }

  @override
  void didUpdateWidget(VirtualPlainEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.source != _source) {
      final before = _source;
      _source = widget.source;
      if (_emitPending) {
        // Typed in the last moment, not handed over yet: it goes into the new
        // text, and from there to the page.
        _replaceControllers(
          mergedText(before: before, mine: _readSource(), theirs: _source),
        );
        _emitTimer?.cancel();
        _emitTimer = Timer(Duration.zero, flush);
      } else {
        _replaceControllers(_source);
      }
      _undo.clear();
      _redo.clear();
    }
  }

  /// Shows [source], in which another device changed this same note. A line
  /// that stays keeps its field, so the caret and the keyboard stay too. Call
  /// [flush] first.
  void takeSource(String source) {
    if (source == _source) return;
    _show(source);
    _undo.clear();
    _redo.clear();
    widget.onHistoryChanged?.call();
  }

  /// With [caret], a place in [source], the active line moves there, so the
  /// keyboard stays and the next letters land where the text changed.
  void _show(String source, {int? caret}) {
    final next = source.split('\n');
    final old = _controllers;
    final shortest = min(old.length, next.length);
    var start = 0;
    while (start < shortest && old[start].text == next[start]) {
      start++;
    }
    var end = 0;
    while (end < shortest - start &&
        old[old.length - 1 - end].text == next[next.length - 1 - end]) {
      end++;
    }
    final kept = [...old.take(start)];
    for (var i = start; i < next.length - end; i++) {
      kept.add(
        i < old.length - end
            ? (old[i]..value = movedValue(old[i].value, next[i]))
            : TextEditingController(text: next[i]),
      );
    }
    kept.addAll(old.skip(old.length - end));
    final active = _active;
    if (caret != null && active != null && old.contains(active)) {
      final line = '\n'.allMatches(source.substring(0, caret)).length;
      final from = kept.indexOf(active);
      if (from >= 0) {
        kept[from] = kept[line]..value = TextEditingValue(text: next[from]);
      }
      kept[line] = active
        ..value = TextEditingValue(
          text: next[line],
          selection: TextSelection.collapsed(
            offset: caret == 0
                ? 0
                : caret - source.lastIndexOf('\n', caret - 1) - 1,
          ),
        );
    }
    final gone = [...old]..removeWhere(kept.toSet().contains);
    setState(() {
      _source = source;
      _controllers = kept;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final controller in gone) {
        controller.dispose();
      }
    });
  }

  String _readSource() =>
      _controllers.map((controller) => controller.text).join('\n');

  void _changed() {
    final undoWasEmpty = _undo.isEmpty;
    final redoWasNotEmpty = _redo.isNotEmpty;
    if (!_emitPending) {
      _undo.add(_source);
      // Each step is a whole copy: fewer steps for a very long page.
      var size = _undo.fold(0, (sum, step) => sum + step.length);
      while (_undo.length > 100 || size > _undoSize && _undo.length > 1) {
        size -= _undo.removeAt(0).length;
      }
    }
    _redo.clear();
    _emitPending = true;
    _emitTimer?.cancel();
    _emitTimer = Timer(const Duration(milliseconds: 300), () {
      _emitPending = false;
      _source = _readSource();
      widget.onChanged(_source);
    });
    if (undoWasEmpty != _undo.isEmpty || redoWasNotEmpty != _redo.isNotEmpty) {
      widget.onHistoryChanged?.call();
    }
  }

  void _restore(String source) {
    _show(
      source,
      caret: editedValue(_readSource(), source).selection.extentOffset,
    );
    _emitTimer?.cancel();
    _emitPending = false;
    widget.onChanged(source);
    widget.onHistoryChanged?.call();
  }

  bool get hasPendingChanges => _emitPending;

  void flush() {
    if (!_emitPending) return;
    _emitTimer?.cancel();
    _emitPending = false;
    _source = _readSource();
    widget.onChanged(_source);
  }

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  void undo() {
    if (_undo.isEmpty) return;
    final current = _readSource();
    final previous = _undo.removeLast();
    _redo.add(current);
    _restore(previous);
  }

  void redo() {
    if (_redo.isEmpty) return;
    final current = _readSource();
    final next = _redo.removeLast();
    _undo.add(current);
    _restore(next);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _emitTimer?.cancel();
    if (_emitPending) widget.onChanged(_readSource());
    for (final controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Actions(
    // A line's own undo knows only that line: Ctrl+Z after joining two lines
    // took the upper one away.
    actions: {
      UndoTextIntent: CallbackAction<UndoTextIntent>(onInvoke: (_) => undo()),
      RedoTextIntent: CallbackAction<RedoTextIntent>(onInvoke: (_) => redo()),
    },
    child: _page(context),
  );

  Widget _page(BuildContext context) => CustomScrollView(
    controller: widget.pageScroll ?? _scrollController,
    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.manual,
    slivers: [
      if (widget.above case final above?) SliverToBoxAdapter(child: above),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(
          kEditorInset,
          kSpace8,
          kEditorInset,
          kSpace24,
        ),
        sliver: SliverList.builder(
          itemCount: _controllers.length,
          itemBuilder: _line,
          findChildIndexCallback: (key) {
            final line = _controllers.indexWhere(
              (controller) => identical((key as ObjectKey).value, controller),
            );
            return line < 0 ? null : line;
          },
        ),
      ),
      ...widget.below,
    ],
  );

  /// Each line is a field of its own: Backspace at its start and Delete at
  /// its end join it with its neighbour.
  KeyEventResult _joinKey(int index, KeyEvent event) {
    if (event is KeyUpEvent || widget.readOnly) return KeyEventResult.ignored;
    final value = _controllers[index].value;
    if (!value.selection.isCollapsed || value.composing.isValid) {
      return KeyEventResult.ignored;
    }
    final at = value.selection.extentOffset;
    final int first;
    if (event.logicalKey == LogicalKeyboardKey.backspace && at == 0) {
      first = index - 1;
    } else if (event.logicalKey == LogicalKeyboardKey.delete &&
        at == value.text.length) {
      first = index;
    } else {
      return KeyEventResult.ignored;
    }
    if (first < 0 || first + 1 >= _controllers.length) {
      return KeyEventResult.ignored;
    }
    // The field with the keyboard stays; the other one goes.
    final kept = _controllers[index];
    final gone = _controllers[first == index ? index + 1 : first];
    final head = _controllers[first].text;
    final joined = head + _controllers[first + 1].text;
    setState(() {
      kept.value = TextEditingValue(
        text: joined,
        selection: TextSelection.collapsed(offset: head.length),
      );
      _controllers = [
        for (final line in _controllers)
          if (!identical(line, gone)) line,
      ];
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => gone.dispose());
    _changed();
    return KeyEventResult.handled;
  }

  Widget _line(BuildContext context, int index) => Focus(
    key: ObjectKey(_controllers[index]),
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (focused) {
      if (focused) _active = _controllers[index];
    },
    onKeyEvent: (_, event) => _joinKey(index, event),
    child: _field(context, index),
  );

  Widget _field(BuildContext context, int index) => Semantics(
    label: 'Page text',
    child: TextField(
      readOnly: widget.readOnly,
      controller: _controllers[index],
      maxLines: null,
      minLines: 1,
      textAlignVertical: TextAlignVertical.top,
      style: Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.55),
      decoration: InputDecoration(
        border: InputBorder.none,
        hintText: _controllers.length == 1 ? widget.hintText : null,
        contentPadding: const EdgeInsets.symmetric(vertical: 6),
      ),
      onChanged: (_) => _changed(),
    ),
  );
}
