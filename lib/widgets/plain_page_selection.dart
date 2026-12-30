import 'dart:async';
import 'dart:math';

import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart'
    show
        PipelineOwner,
        RenderEditable,
        RenderProxyBox,
        RenderSliverMultiBoxAdaptor;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../rich_editor/drag_scroll.dart';

/// A selection over several lines of a page in which every line is a text
/// field of its own (`VirtualPlainEditor`).
///
/// Inside one line the field selects by itself. As soon as a drag, a handle or
/// Shift with an arrow leaves that line, the selection becomes one of the page:
/// offsets into the whole text, painted behind the lines on screen. The lines
/// rest then, and a field of one hidden letter has the keyboard: what changes
/// that letter replaces the selection.
mixin PlainPageSelection<T extends StatefulWidget> on State<T> {
  List<TextEditingController> get lines;
  GlobalKey get listKey;
  ScrollController get scroll;
  bool get canEdit;
  FocusNode? focusOf(TextEditingController line);

  /// Puts [text] in place of the page's text from [start] to [end], as one
  /// step of Undo, with the cursor behind it.
  void replaceText(int start, int end, String text);

  /// Puts the cursor there, with its line on screen.
  void goTo(int offset);

  /// The selection over the page; null while a line has its own.
  final pageSelection = ValueNotifier<TextSelection?>(null);
  bool get selectsPage => pageSelection.value != null;

  static const _letter = '\u200b';
  static const _slop = 4.0;

  final _viewKey = GlobalKey();
  final _handlesKey = GlobalKey();
  final _keyboardFocus = FocusNode(debugLabel: 'page selection');
  final _keyboard = TextEditingController();
  final _menu = ContextMenuController();
  late final SelectionDragScroll _dragScroll;
  late final _resized = _Resized(_screenChanges);

  /// Waits until the screen keyboard stands still.
  Timer? _settled;

  /// The menu went for a moment and comes back.
  bool _menuBack = false;
  bool _endOnScreen = false;

  /// Where each line starts in the page; the text rests while it is selected.
  List<int>? _starts;

  int? _pointer;
  Offset _down = Offset.zero;

  /// The end that stays, for a mouse.
  int? _anchor;

  /// The line in which a finger may move a selection, as it was before.
  ({TextEditingController line, TextSelection selection})? _touched;
  bool? _grabbedBase;
  Offset _grab = Offset.zero;
  bool _byTouch = false;

  /// A finger selected while no screen keyboard was open: it stays closed.
  bool _quiet = false;

  @override
  void initState() {
    super.initState();
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    WidgetsBinding.instance.addObserver(_resized);
    _dragScroll = SelectionDragScroll(
      selection: () =>
          pageSelection.value ?? const TextSelection.collapsed(offset: -1),
      select: (selection) => pageSelection.value = selection,
      offsetAt: _offsetAt,
      view: () => _viewKey.currentContext,
      scroll: () => scroll,
    );
    _keyboardFocus
      ..addListener(_keyboardMoved)
      ..onKeyEvent = _onKey;
  }

  /// Another screen on top hides the page, but not a menu above everything.
  bool _onTop = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _onTop = ModalRoute.isCurrentOf(context) ?? true;
    if (!_onTop) _hideMenu();
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    WidgetsBinding.instance.removeObserver(_resized);
    _settled?.cancel();
    _dragScroll.dispose();
    _menu.remove();
    _keyboardFocus.dispose();
    _keyboard.dispose();
    pageSelection.dispose();
    super.dispose();
  }

  // ── The text and its places ───────────────────────────────────────────────

  String get _text => lines.map((line) => line.text).join('\n');

  List<int> _lineStarts() {
    if (_starts case final known?) return known;
    var at = 0;
    return [
      for (final line in lines)
        () {
          final start = at;
          at += line.text.length + 1;
          return start;
        }(),
    ];
  }

  static int _lineOf(List<int> starts, int offset) {
    var (low, high) = (0, starts.length - 1);
    while (low < high) {
      final middle = (low + high + 1) >> 1;
      starts[middle] <= offset ? low = middle : high = middle - 1;
    }
    return low;
  }

  /// The lines that exist now, those near the screen, first to last.
  Iterable<(int, RenderBox, RenderEditable)> _built() sync* {
    final list = listKey.currentContext?.findRenderObject();
    if (list is! RenderSliverMultiBoxAdaptor || !list.attached) return;
    for (
      RenderBox? child = list.firstChild;
      child != null;
      child = list.childAfter(child)
    ) {
      final field = _fieldIn(child);
      if (child.hasSize && field != null) {
        yield (list.indexOf(child), child, field);
      }
    }
  }

  /// The place in the page nearest to a point of the screen.
  int? _offsetAt(Offset global) {
    (int, RenderEditable)? nearest;
    for (final (index, box, field) in _built()) {
      if (index >= lines.length) break;
      if (nearest != null && box.localToGlobal(Offset.zero).dy > global.dy) {
        break;
      }
      nearest = (index, field);
    }
    if (nearest == null) return null;
    final (index, field) = nearest;
    final inLine = field.getPositionForPoint(global).offset;
    return _lineStarts()[index] + min(inLine, lines[index].text.length);
  }

  /// Where the cursor would stand at [offset] on the screen; null when that
  /// line does not exist now.
  Rect? _caretAt(int offset) {
    final starts = _lineStarts();
    final line = _lineOf(starts, offset);
    for (final (index, _, field) in _built()) {
      if (index != line) continue;
      final rect = field.getLocalRectForCaret(
        TextPosition(offset: offset - starts[line]),
      );
      return field.localToGlobal(rect.topLeft) & rect.size;
    }
    return null;
  }

  // ── Start, change, end ────────────────────────────────────────────────────

  void _select(int base, int extent) {
    _hideMenu();
    final begins = !selectsPage;
    if (begins) {
      _starts = _lineStarts();
      _quiet = _byTouch && View.of(context).viewInsets.bottom == 0;
    }
    pageSelection.value = TextSelection(baseOffset: base, extentOffset: extent);
    if (!begins) return;
    _keyboard.value = const TextEditingValue(
      text: _letter,
      selection: TextSelection(baseOffset: 0, extentOffset: 1),
    );
    for (final line in lines) {
      if (line.selection.isValid && !line.selection.isCollapsed) {
        line.selection = TextSelection.collapsed(
          offset: line.selection.extentOffset,
        );
      }
    }
    // The lines rest and the hidden field comes.
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) => _takeKeyboard());
  }

  void _takeKeyboard() {
    if (mounted && selectsPage) _keyboardFocus.requestFocus();
  }

  void _keyboardMoved() {
    // While a button is down a line may ask for the keyboard once more.
    if (_keyboardFocus.hasFocus || !selectsPage || _pointer != null) return;
    if (lines.any((line) => focusOf(line)?.hasFocus ?? false)) {
      clearPageSelection();
    }
  }

  void selectWholePage() =>
      _select(0, _lineStarts().last + lines.last.text.length);

  /// Call it when the text changes from elsewhere.
  void clearPageSelection() {
    _starts = null;
    _hideMenu();
    if (!selectsPage) return;
    pageSelection.value = null;
    if (mounted) setState(() {});
  }

  void _caretTo(int offset) {
    clearPageSelection();
    goTo(offset);
  }

  void _replace(String text) {
    final selection = pageSelection.value;
    if (selection == null || !canEdit) return;
    clearPageSelection();
    replaceText(selection.start, selection.end, text);
  }

  Future<void> _copy({bool cut = false}) async {
    final selection = pageSelection.value;
    if (selection == null) return;
    _hideMenu();
    final text = _text;
    // A cut waits: without a copy in the clipboard the text would be gone.
    final kept = await guarded(
      context,
      'copy the text',
      () => Clipboard.setData(ClipboardData(text: selection.textInside(text))),
    );
    if (kept &&
        cut &&
        mounted &&
        _text == text &&
        pageSelection.value == selection) {
      _replace('');
    }
  }

  Future<void> _paste() async {
    final selection = pageSelection.value;
    final before = _text;
    _hideMenu();
    ClipboardData? data;
    await guarded(
      context,
      'paste the text',
      () async => data = await Clipboard.getData(Clipboard.kTextPlain),
    );
    // Typed or marked something else meanwhile: that would be replaced.
    if (!mounted || _text != before || pageSelection.value != selection) return;
    if (data?.text case final text?) _replace(text);
  }

  // ── Mouse and finger ──────────────────────────────────────────────────────

  void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent) {
      if (event.kind == PointerDeviceKind.touch) _touchDown(event);
    } else if (event.pointer != _pointer) {
      return;
    } else if (event is PointerMoveEvent) {
      if (_anchor != null) {
        _mouseMoved(event.position);
      } else {
        _touchMoved(event.position);
      }
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _pointerUp();
    }
  }

  void _mouseDown(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.mouse) return;
    _byTouch = false;
    final at = _offsetAt(event.position);
    if (at == null) return;
    final selected = pageSelection.value;
    if (event.buttons == kSecondaryButton) {
      if (selected == null) return;
      selected.start <= at && at <= selected.end
          ? _showMenu(event.position)
          : _caretTo(at);
      return;
    }
    if (event.buttons != kPrimaryButton) return;
    _pointer = event.pointer;
    _down = event.position;
    _anchor = at;
    if (!HardwareKeyboard.instance.isShiftPressed) return;
    if (selected != null) {
      _anchor = selected.baseOffset;
      _select(_anchor!, at);
      return;
    }
    final starts = _lineStarts();
    for (final (index, line) in lines.indexed) {
      if (!(focusOf(line)?.hasFocus ?? false)) continue;
      if (index != _lineOf(starts, at) && line.selection.isValid) {
        _anchor = starts[index] + line.selection.baseOffset;
        _select(_anchor!, at);
      }
      return;
    }
  }

  void _mouseMoved(Offset position) {
    final to = _offsetAt(position);
    if (to == null || (position - _down).distance < _slop) return;
    final starts = _lineStarts();
    final view = _viewKey.currentContext?.findRenderObject() as RenderBox?;
    final y = view?.globalToLocal(position).dy ?? 0;
    // At an edge the page scrolls, also inside one long line.
    final atEdge = view != null && (y < 0 || y > view.size.height);
    if (selectsPage ||
        atEdge ||
        _lineOf(starts, to) != _lineOf(starts, _anchor!)) {
      _select(_anchor!, to);
    }
  }

  /// The part around a selection handle that takes a finger.
  static Rect _handleArea(Rect caret, {required bool start}) => Rect.fromCenter(
    center: caret.bottomLeft + Offset(start ? -11 : 11, 11),
    width: kMinInteractiveDimension,
    height: kMinInteractiveDimension,
  );

  void _touchDown(PointerDownEvent event) {
    _touched = null;
    _grabbedBase = null;
    _anchor = null;
    if (_pointer != null || selectsPage) return;
    _byTouch = true;
    _pointer = event.pointer;
    _down = event.position;
    for (final (index, line) in lines.indexed) {
      if (!(focusOf(line)?.hasFocus ?? false)) continue;
      final selection = line.selection;
      _touched = (line: line, selection: selection);
      if (!selection.isValid || selection.isCollapsed) return;
      final start = _lineStarts()[index];
      for (final isStart in [false, true]) {
        final offset = isStart ? selection.start : selection.end;
        final caret = _caretAt(start + offset);
        if (caret == null ||
            !_handleArea(caret, start: isStart).contains(event.position)) {
          continue;
        }
        _grabbedBase = isStart;
        _grab = event.position - caret.center;
        return;
      }
      return;
    }
  }

  void _touchMoved(Offset position) {
    final line = lines
        .where((line) => focusOf(line)?.hasFocus ?? false)
        .firstOrNull;
    if (selectsPage) {
      final to = _offsetAt(position - _grab);
      if (to != null) _select(pageSelection.value!.baseOffset, to);
      return;
    }
    if (line == null || line.selection.isCollapsed) return;
    final grabbed = _grabbedBase;
    // Without a handle only a long press may select, and it does so after the
    // finger came down.
    if (grabbed == null &&
        identical(line, _touched?.line) &&
        line.selection == _touched?.selection) {
      return;
    }
    final to = _offsetAt(position - _grab);
    final starts = _lineStarts();
    final index = lines.indexOf(line);
    if (to == null || _lineOf(starts, to) == index) return;
    final movesStart = grabbed ?? to < starts[index];
    _select(
      starts[index] + (movesStart ? line.selection.end : line.selection.start),
      to,
    );
  }

  void _pointerUp() {
    final (anchor, selection) = (_anchor, pageSelection.value);
    final moved = selection != null && !selection.isCollapsed;
    _anchor = null;
    _touched = null;
    _grab = Offset.zero;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pointer = null;
      if (!mounted || !selectsPage) return;
      if (moved) {
        _takeKeyboard();
        if (_byTouch) _touchEnded();
      } else if (anchor != null) {
        _caretTo(selection!.extentOffset);
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  // ── Keys ──────────────────────────────────────────────────────────────────

  /// Shift with an arrow in the line [index], at its edge: the selection goes
  /// on in the next line.
  bool extendsOverLine(int index, KeyEvent event) {
    if (event is KeyUpEvent || !HardwareKeyboard.instance.isShiftPressed) {
      return false;
    }
    final selection = lines[index].selection;
    if (!selection.isValid || lines[index].value.composing.isValid) {
      return false;
    }
    final start = _lineStarts()[index];
    final (at, end) = (selection.extentOffset, lines[index].text.length);
    bool sameRow(int other) =>
        _caretAt(start + at)?.top == _caretAt(start + other)?.top;
    final leaves = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => at == 0 && index > 0,
      LogicalKeyboardKey.arrowUp => index > 0 && sameRow(0),
      LogicalKeyboardKey.arrowRight => at == end && index < lines.length - 1,
      LogicalKeyboardKey.arrowDown => index < lines.length - 1 && sameRow(end),
      _ => false,
    };
    if (!leaves) return false;
    final to = _step(start + at, event.logicalKey);
    if (to == null) return false;
    _byTouch = false;
    _select(start + selection.baseOffset, to);
    return true;
  }

  /// The place one [arrow] away from [offset].
  int? _step(int offset, LogicalKeyboardKey arrow) {
    final text = _text;
    if (arrow == LogicalKeyboardKey.arrowLeft) {
      return offset == 0
          ? 0
          : CharacterBoundary(text).getLeadingTextBoundaryAt(offset - 1);
    }
    if (arrow == LogicalKeyboardKey.arrowRight) {
      return CharacterBoundary(text).getTrailingTextBoundaryAt(offset) ??
          text.length;
    }
    final down = arrow == LogicalKeyboardKey.arrowDown;
    if (!down && arrow != LogicalKeyboardKey.arrowUp) return null;
    final caret = _caretAt(offset);
    if (caret != null) {
      // Rows of one line touch; between two lines there is a small gap.
      for (final gap in [0.5, 1.0, 1.5]) {
        final row = caret.height * gap + 1;
        final to = _offsetAt(
          Offset(caret.left, down ? caret.bottom + row : caret.top - row),
        );
        if (to != null && (down ? to > offset : to < offset)) return to;
      }
    }
    final starts = _lineStarts();
    final line = _lineOf(starts, offset) + (down ? 1 : -1);
    return line < 0
        ? 0
        : line >= starts.length
        ? text.length
        : starts[line];
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final selection = pageSelection.value;
    if (event is KeyUpEvent || selection == null) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      _caretTo(selection.extentOffset);
      return KeyEventResult.handled;
    }
    final to = _step(selection.extentOffset, key);
    if (to == null) return KeyEventResult.ignored;
    if (HardwareKeyboard.instance.isShiftPressed) {
      _select(selection.baseOffset, to);
      _bringIntoView(to);
    } else {
      _caretTo(
        key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowUp
            ? selection.start
            : selection.end,
      );
    }
    return KeyEventResult.handled;
  }

  void _bringIntoView(int offset) {
    final caret = _caretAt(offset);
    final area = _area();
    if (caret == null || area == null || !scroll.hasClients) return;
    final past = caret.top < area.top
        ? caret.top - area.top
        : max(
            0.0,
            // Its handle hangs below the text.
            caret.bottom +
                (_byTouch ? kMinInteractiveDimension : 0) -
                area.bottom,
          );
    if (past == 0) return;
    scroll.jumpTo(
      (scroll.offset + past).clamp(
        scroll.position.minScrollExtent,
        scroll.position.maxScrollExtent,
      ),
    );
  }

  // ── What it looks like ────────────────────────────────────────────────────

  /// [field] with the part of line [index] that is selected behind it.
  Widget selectableLine(int index, Widget field) => _SelectedLine(
    key: ObjectKey(lines[index]),
    selection: pageSelection,
    startOfLine: () => index < (_starts?.length ?? 0) ? _starts![index] : null,
    color:
        TextSelectionTheme.of(context).selectionColor ??
        Theme.of(context).colorScheme.primary.withValues(alpha: 0.4),
    child: IgnorePointer(ignoring: selectsPage, child: field),
  );

  /// The menu of one line; its "Select all" takes the whole page. A line that
  /// a finger selects in is read only and offers no Cut and Paste of its own:
  /// then the selection becomes one of the page, which has them.
  Widget lineMenu(BuildContext context, EditableTextState state) {
    final index = lines.indexOf(state.widget.controller);
    final selection = state.textEditingValue.selection;
    void onPage(VoidCallback action) {
      state.hideToolbar();
      final start = _lineStarts()[index];
      _select(start + selection.start, start + selection.end);
      action();
    }

    final marked =
        canEdit &&
        state.widget.readOnly &&
        index >= 0 &&
        selection.isValid &&
        !selection.isCollapsed;
    final items = [
      if (marked)
        ContextMenuButtonItem(
          type: ContextMenuButtonType.cut,
          onPressed: () => onPage(() => _copy(cut: true)),
        ),
      for (final item in state.contextMenuButtonItems)
        item.type == ContextMenuButtonType.selectAll
            ? item.copyWith(
                onPressed: () {
                  state.hideToolbar();
                  _selectAllFromMenu();
                },
              )
            : item,
      if (marked)
        ContextMenuButtonItem(
          type: ContextMenuButtonType.paste,
          onPressed: () => onPage(_paste),
        ),
    ];
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: state.contextMenuAnchors,
      buttonItems: items,
    );
  }

  void _hideMenu() {
    _menuBack = false;
    _menu.remove();
  }

  void _showMenuNextFrame() {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _showMenu(null))
      ..scheduleFrame();
  }

  /// A finger let go: the end that it moved stays in reach with its handle.
  void _touchEnded({bool base = false}) {
    final selection = pageSelection.value;
    if (selection == null) return;
    _bringIntoView(base ? selection.baseOffset : selection.extentOffset);
    _showMenuNextFrame();
  }

  void _selectAllFromMenu() {
    selectWholePage();
    _showMenuNextFrame();
  }

  /// A finger has no other way to the menu, so it comes back after the page
  /// scrolled or the screen keyboard came or went.
  void _screenChanges() {
    if (!mounted || !selectsPage || !_byTouch) return;
    if (!(_settled?.isActive ?? false)) {
      _menuBack = _menu.isShown;
      _menu.remove();
      final end = _caretAt(pageSelection.value!.extentOffset);
      _endOnScreen = end != null && (_area()?.overlaps(end) ?? false);
    }
    _settled?.cancel();
    _settled = Timer(const Duration(milliseconds: 120), () {
      final selection = pageSelection.value;
      if (!mounted || selection == null) return;
      final back = _menuBack;
      if (_endOnScreen) _bringIntoView(selection.extentOffset);
      if (back) _showMenuNextFrame();
    });
  }

  bool _onScroll(ScrollNotification scroll) {
    if (scroll is ScrollStartNotification) {
      _menuBack = _menuBack || (_byTouch && _menu.isShown);
      _menu.remove();
    } else if (scroll is ScrollEndNotification && _menuBack) {
      _menuBack = false;
      _showMenuNextFrame();
    }
    return false;
  }

  /// The part of the screen that shows the page, without the screen keyboard.
  Rect? _area() {
    final box = _viewKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final area = box.localToGlobal(Offset.zero) & box.size;
    final view = View.of(context);
    final free =
        (view.physicalSize.height - view.viewInsets.bottom) /
        view.devicePixelRatio;
    return Rect.fromLTRB(
      area.left,
      area.top,
      area.right,
      max(area.top, min(area.bottom, free)),
    );
  }

  void _showMenu(Offset? at) {
    if (!mounted || !selectsPage || !_onTop) return;
    final screen = _area();
    if (screen == null) return;
    final caret = _caretAt(pageSelection.value!.start);
    final last = _caretAt(pageSelection.value!.end);
    Offset inView(Offset point) => Offset(
      point.dx.clamp(screen.left, screen.right),
      point.dy.clamp(screen.top, screen.bottom),
    );
    // Above the start, else above the end, so it covers no handle.
    bool hasRoom(Rect? caret) =>
        caret != null &&
        caret.top > screen.top + kMinInteractiveDimension + kSpace8 &&
        caret.top < screen.bottom;
    final place =
        at ??
        (hasRoom(caret) || !hasRoom(last) ? caret : last)?.topCenter ??
        screen.topCenter;
    // The menu hangs from this point and must end above the screen keyboard.
    final lowest = max(
      screen.top,
      screen.bottom - 2 * kMinInteractiveDimension,
    );
    final lowestText = last != null && last.top < screen.bottom ? last : caret;
    final under = inView(
      (lowestText?.bottomCenter ?? place) + const Offset(0, kSpace24),
    );
    final below = Offset(under.dx, min(under.dy, lowest));
    _menu.show(
      context: context,
      contextMenuBuilder: (_) => AdaptiveTextSelectionToolbar.buttonItems(
        anchors: TextSelectionToolbarAnchors(
          primaryAnchor: inView(place),
          // Without room above the text it stands below, under the handle.
          secondaryAnchor: at != null || lowestText == null ? null : below,
        ),
        buttonItems: [
          if (canEdit)
            ContextMenuButtonItem(
              type: ContextMenuButtonType.cut,
              onPressed: () => _copy(cut: true),
            ),
          ContextMenuButtonItem(
            type: ContextMenuButtonType.copy,
            onPressed: _copy,
          ),
          if (canEdit)
            ContextMenuButtonItem(
              type: ContextMenuButtonType.paste,
              onPressed: _paste,
            ),
          ContextMenuButtonItem(
            type: ContextMenuButtonType.selectAll,
            onPressed: _selectAllFromMenu,
          ),
        ],
      ),
    );
  }

  void _dragHandle({required bool base, required Offset global}) {
    final selection = pageSelection.value;
    final to = _offsetAt(global - _grab);
    if (selection == null || to == null) return;
    final next = base
        ? selection.copyWith(baseOffset: to)
        : selection.copyWith(extentOffset: to);
    // The two handles never lie on each other.
    if (!next.isCollapsed) _select(next.baseOffset, next.extentOffset);
  }

  Widget _handle({required bool base}) => ValueListenableBuilder(
    valueListenable: pageSelection,
    builder: (context, selection, _) {
      if (selection == null) return const SizedBox.shrink();
      final start = base == (selection.baseOffset <= selection.extentOffset);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onPanStart: (details) {
          final caret = _caretAt(
            base ? selection.baseOffset : selection.extentOffset,
          );
          _grab = caret == null
              ? Offset.zero
              : details.globalPosition - caret.center;
        },
        onPanUpdate: (details) =>
            _dragHandle(base: base, global: details.globalPosition),
        onPanEnd: (_) => _touchEnded(base: base),
        child: SizedBox.square(
          dimension: kMinInteractiveDimension,
          child: Center(
            child: materialTextSelectionHandleControls.buildHandle(
              context,
              start
                  ? TextSelectionHandleType.left
                  : TextSelectionHandleType.right,
              kSpace24,
            ),
          ),
        ),
      );
    },
  );

  /// The whole page: [child] is its scroll view.
  Widget selectablePage(Widget child) => Actions(
    actions: {
      SelectAllTextIntent: CallbackAction<SelectAllTextIntent>(
        onInvoke: (_) => selectWholePage(),
      ),
    },
    child: Stack(
      children: [
        Listener(
          key: _viewKey,
          onPointerDown: _mouseDown,
          child: GestureDetector(
            // The lines take no tap while the page is selected.
            onTapUp: !selectsPage
                ? null
                : (details) {
                    if (HardwareKeyboard.instance.isShiftPressed) return;
                    final at = _offsetAt(details.globalPosition);
                    if (at != null) _caretTo(at);
                  },
            onLongPressStart: !selectsPage
                ? null
                : (details) {
                    final at = _offsetAt(details.globalPosition);
                    final selection = pageSelection.value;
                    if (at == null || selection == null) return;
                    selection.start <= at && at <= selection.end
                        ? _showMenu(details.globalPosition)
                        : _caretTo(at);
                  },
            child: NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: child,
            ),
          ),
        ),
        if (selectsPage) ...[
          if (_byTouch)
            Positioned.fill(
              child: Flow(
                key: _handlesKey,
                delegate: _HandlesFlow(
                  repaint: Listenable.merge([pageSelection, scroll]),
                  places: () {
                    final selection = pageSelection.value;
                    final box = _handlesKey.currentContext?.findRenderObject();
                    if (selection == null || box is! RenderBox) {
                      return const [null, null];
                    }
                    return [
                      for (final offset in [
                        selection.baseOffset,
                        selection.extentOffset,
                      ])
                        if (_caretAt(offset) case final caret?)
                          _handleArea(
                                caret,
                                start: offset == selection.start,
                              ).topLeft -
                              box.localToGlobal(Offset.zero)
                        else
                          null,
                    ];
                  },
                ),
                children: [_handle(base: true), _handle(base: false)],
              ),
            ),
          Positioned(left: 0, bottom: 0, width: 1, height: 1, child: _hidden()),
        ],
      ],
    ),
  );

  /// Has the keyboard while the page is selected.
  Widget _hidden() => Actions(
    actions: {
      CopySelectionTextIntent: CallbackAction<CopySelectionTextIntent>(
        onInvoke: (intent) => _copy(cut: intent.collapseSelection && canEdit),
      ),
      PasteTextIntent: CallbackAction<PasteTextIntent>(
        onInvoke: (_) => _paste(),
      ),
    },
    child: Opacity(
      opacity: 0,
      child: Semantics(
        label: 'Selected text',
        child: EditableText(
          controller: _keyboard,
          focusNode: _keyboardFocus,
          // As in SelectWithoutKeyboard: a read-only field opens no keyboard.
          readOnly: !canEdit || _quiet,
          maxLines: null,
          keyboardType: TextInputType.multiline,
          style: Theme.of(context).textTheme.bodyLarge!,
          cursorColor: const Color(0x00000000),
          backgroundCursorColor: const Color(0x00000000),
          onTapOutside: (_) {},
          onChanged: (value) {
            if (value != _letter) _replace(value.replaceAll(_letter, ''));
          },
        ),
      ),
    ),
  );
}

class _Resized with WidgetsBindingObserver {
  _Resized(this.changed);

  final VoidCallback changed;

  @override
  void didChangeMetrics() => changed();
}

RenderEditable? _fieldIn(RenderObject object) {
  if (object is RenderEditable) return object;
  RenderEditable? found;
  object.visitChildren((child) => found ??= _fieldIn(child));
  return found;
}

/// Paints the selected part of one line behind it.
class _SelectedLine extends SingleChildRenderObjectWidget {
  const _SelectedLine({
    super.key,
    required this.selection,
    required this.startOfLine,
    required this.color,
    required super.child,
  });

  final ValueNotifier<TextSelection?> selection;
  final ValueGetter<int?> startOfLine;
  final Color color;

  @override
  _RenderSelectedLine createRenderObject(BuildContext context) =>
      _RenderSelectedLine(selection, startOfLine, color);

  @override
  void updateRenderObject(BuildContext context, _RenderSelectedLine line) {
    line
      ..startOfLine = startOfLine
      ..color = color
      ..markNeedsPaint();
  }
}

class _RenderSelectedLine extends RenderProxyBox {
  _RenderSelectedLine(this.selection, this.startOfLine, this.color);

  final ValueNotifier<TextSelection?> selection;
  ValueGetter<int?> startOfLine;
  Color color;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    selection.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    selection.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final selected = selection.value;
    final start = startOfLine();
    final field = _fieldIn(this);
    if (selected != null && start != null && field != null) {
      final length = field.plainText.length;
      final from = max(selected.start - start, 0);
      final to = min(selected.end - start, length);
      final paint = Paint()..color = color;
      final origin = offset + field.localToGlobal(Offset.zero, ancestor: this);
      if (from < to) {
        for (final box in field.getBoxesForSelection(
          TextSelection(baseOffset: from, extentOffset: to),
        )) {
          context.canvas.drawRect(box.toRect().shift(origin), paint);
        }
      }
      // The line end is selected too: shows on an empty line.
      if (from <= length && selected.end - start > length) {
        final caret = field.getLocalRectForCaret(TextPosition(offset: length));
        context.canvas.drawRect(
          (caret.topLeft & Size(kSpace4, caret.height)).shift(origin),
          paint,
        );
      }
    }
    super.paint(context, offset);
  }
}

class _HandlesFlow extends FlowDelegate {
  _HandlesFlow({required super.repaint, required this.places});

  final List<Offset?> Function() places;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      constraints.loosen();

  @override
  void paintChildren(FlowPaintingContext context) {
    for (final (i, place) in places().indexed) {
      if (place == null || place.dy < -kMinInteractiveDimension) continue;
      context.paintChild(
        i,
        transform: Matrix4.translationValues(place.dx, place.dy, 0),
      );
    }
  }

  @override
  bool shouldRepaint(_HandlesFlow old) => true;
}
