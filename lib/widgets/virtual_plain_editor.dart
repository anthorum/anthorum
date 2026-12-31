import 'dart:async';
import 'dart:math';

import 'package:flutter/rendering.dart' show RenderSliverMultiBoxAdaptor;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../live/late_keys.dart';
import '../live/live_text.dart' show editedValue, mergedText, movedValue;
import 'package:anthorum_ui/ds/constants.dart';

import '../rich_editor/editor_focus.dart';
import 'plain_page_selection.dart';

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

class VirtualPlainEditorState extends State<VirtualPlainEditor>
    with PlainPageSelection {
  final _scrollController = ScrollController();
  static const _undoSize = 10 * 1000 * 1000;
  Timer? _emitTimer;
  Timer? _emitLatest;
  bool _emitPending = false;
  final _undo = <String>[];
  final _redo = <String>[];
  late List<TextEditingController> _controllers;
  late String _source;
  final _focus = <TextEditingController, EditorFocusNode>{};
  final _listKey = GlobalKey();

  @override
  List<TextEditingController> get lines => _controllers;
  @override
  GlobalKey get listKey => _listKey;
  @override
  ScrollController get scroll => widget.pageScroll ?? _scrollController;
  @override
  bool get canEdit => !widget.readOnly;
  @override
  FocusNode? focusOf(TextEditingController line) => _focus[line];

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
    clearPageSelection();
    final old = _controllers;
    _controllers = _makeControllers(source);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final controller in old) {
        _drop(controller);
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
        _stopEmit();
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
    _show(source, othersTyped: true);
    _undo.clear();
    _redo.clear();
    widget.onHistoryChanged?.call();
  }

  void _show(String source, {bool othersTyped = false}) {
    clearPageSelection();
    final next = source.split('\n');
    // Undo keeps the fields as they are: it puts the caret in place itself.
    final old = othersTyped
        ? [for (final field in _controllers) ..._oneLineEach(field)]
        : _controllers;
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
    if (othersTyped) {
      for (final field in old.skip(start).take(old.length - end - start)) {
        LateKeys.of(field).othersTyped();
      }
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
    final gone = [...old]..removeWhere(kept.toSet().contains);
    setState(() {
      _source = source;
      _controllers = kept;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final controller in gone) {
        _drop(controller);
      }
    });
  }

  /// The lines of [field], which holds several after Enter. The one with the
  /// caret keeps the field, and so the keyboard.
  List<TextEditingController> _oneLineEach(TextEditingController field) {
    final TextEditingValue(:text, :selection, :composing) = field.value;
    if (!text.contains('\n')) return [field];
    final parts = text.split('\n');
    var mine = 0, start = 0;
    while (mine < parts.length - 1 &&
        selection.extentOffset > start + parts[mine].length) {
      start += parts[mine++].length + 1;
    }
    final end = start + parts[mine].length;
    LateKeys.of(field).othersTyped();
    field.value = TextEditingValue(
      text: parts[mine],
      selection: selection.isValid
          ? selection.copyWith(
              baseOffset: selection.baseOffset.clamp(start, end) - start,
              extentOffset: selection.extentOffset - start,
            )
          : selection,
      composing: composing.start >= start && composing.end <= end
          ? TextRange(
              start: composing.start - start,
              end: composing.end - start,
            )
          : TextRange.empty,
    );
    return [
      for (final (i, part) in parts.indexed)
        i == mine ? field : TextEditingController(text: part),
    ];
  }

  void _drop(TextEditingController controller) {
    _focus.remove(controller)?.dispose();
    controller.dispose();
  }

  @override
  void replaceText(int start, int end, String text) {
    // What was typed just before is a step of its own.
    flush();
    final before = _source;
    _changed();
    _show(before.replaceRange(start, end, text));
    _source = before;
    goTo(start + text.length);
  }

  /// Puts the cursor at [caret] in the page's text, with its line on screen, so
  /// the next letters land where they are seen.
  @override
  void goTo(int caret) {
    // Not by counting line ends: a field holds more than one after Enter.
    var line = 0, offset = caret;
    while (line < _controllers.length - 1 &&
        offset > _controllers[line].text.length) {
      offset -= _controllers[line++].text.length + 1;
    }
    final controller = _controllers[line];
    controller.selection = TextSelection.collapsed(offset: offset);
    // At once where the line is there already: the keyboard then stays open.
    final focus = _focus[controller];
    if (focus?.context != null) focus!.requestFocus();
    _reveal(controller, tries: 20);
  }

  /// Only lines near the screen exist, so a far one is come to in steps.
  void _reveal(TextEditingController controller, {required int tries}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final line = _controllers.indexOf(controller);
      final list = _listKey.currentContext?.findRenderObject();
      if (line < 0 || list is! RenderSliverMultiBoxAdaptor) return;
      final scroll = Scrollable.of(_listKey.currentContext!).position;
      final (first, last) = (list.firstChild, list.lastChild);
      var target = list.constraints.precedingScrollExtent;
      if (first != null && last != null) {
        final (from, to) = (list.indexOf(first), list.indexOf(last));
        if (line >= from && line <= to) {
          final focus = _focus[controller]!..requestFocus();
          for (final policy in [
            ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
            ScrollPositionAlignmentPolicy.keepVisibleAtStart,
          ]) {
            Scrollable.ensureVisible(focus.context!, alignmentPolicy: policy);
          }
          return;
        }
        final top = list.childScrollOffset(first)!;
        final height =
            (list.childScrollOffset(last)! + last.size.height - top) /
            (to - from + 1);
        target += top + (line - from) * height;
      }
      if (tries == 0) return;
      scroll.jumpTo(
        target.clamp(scroll.minScrollExtent, scroll.maxScrollExtent),
      );
      _reveal(controller, tries: tries - 1);
    });
    WidgetsBinding.instance.scheduleFrame();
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
    _emitTimer = Timer(const Duration(milliseconds: 300), flush);
    // Typing without a pause is handed over, and so saved, as well.
    _emitLatest ??= Timer(const Duration(seconds: 2), flush);
    if (undoWasEmpty != _undo.isEmpty || redoWasNotEmpty != _redo.isNotEmpty) {
      widget.onHistoryChanged?.call();
    }
  }

  void _restore(String source) {
    final caret = editedValue(_readSource(), source).selection.extentOffset;
    _show(source);
    _stopEmit();
    _emitPending = false;
    widget.onChanged(source);
    widget.onHistoryChanged?.call();
    goTo(caret);
  }

  bool get hasPendingChanges => _emitPending;

  void _stopEmit() {
    _emitTimer?.cancel();
    _emitLatest?.cancel();
    _emitLatest = null;
  }

  void flush() {
    if (!_emitPending) return;
    _stopEmit();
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
    _stopEmit();
    if (_emitPending) widget.onChanged(_readSource());
    _controllers.forEach(_drop);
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
    child: selectablePage(_page(context)),
  );

  Widget _page(BuildContext context) => CustomScrollView(
    controller: scroll,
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
          key: _listKey,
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
    if (extendsOverLine(index, event)) return KeyEventResult.handled;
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
    WidgetsBinding.instance.addPostFrameCallback((_) => _drop(gone));
    _changed();
    return KeyEventResult.handled;
  }

  Widget _line(BuildContext context, int index) => selectableLine(
    index,
    Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) => _joinKey(index, event),
      child: _field(context, index),
    ),
  );

  Widget _field(BuildContext context, int index) {
    final focus = _focus.putIfAbsent(_controllers[index], EditorFocusNode.new);
    return SelectWithoutKeyboard(
      focusNode: focus,
      enabled: canEdit,
      builder: (context, selecting, tapped) => Semantics(
        label: 'Page text',
        child: TextField(
          readOnly: widget.readOnly || selecting,
          showCursor: canEdit,
          onTap: tapped,
          enableInteractiveSelection: !selectsPage,
          contextMenuBuilder: lineMenu,
          controller: _controllers[index],
          inputFormatters: [LateKeys.of(_controllers[index])],
          focusNode: focus,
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
      ),
    );
  }
}
