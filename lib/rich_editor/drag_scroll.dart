import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderEditable;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// The text of the field below [context], once it is laid out.
RenderEditable? editableIn(BuildContext? context) {
  RenderEditable? found;
  void visit(Element element) {
    if (found != null) return;
    final render = element.renderObject;
    if (render is RenderEditable) {
      found = render;
      return;
    }
    element.visitChildren(visit);
  }

  if (context is Element) visit(context);
  return found;
}

/// Scrolls a page while a selection is dragged to its upper or lower edge, and
/// takes the text that comes into view into the selection.
///
/// A text field does this for its own scroll view only. It listens to every
/// pointer, because the selection handles of a phone lie above the page.
class SelectionDragScroll {
  SelectionDragScroll({
    required this.selection,
    required this.select,
    required this.offsetAt,
    required this.view,
    required this.scroll,
  }) {
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  final ValueGetter<TextSelection> selection;
  final ValueSetter<TextSelection> select;

  /// The place in the text at a point of the screen.
  final int? Function(Offset global) offsetAt;

  /// The part of the page on screen, and what moves it.
  final ValueGetter<BuildContext?> view;
  final ValueGetter<ScrollController?> scroll;

  RenderBox? get _box => view()?.findRenderObject() as RenderBox?;

  /// This near to an edge the page starts to move, faster further out.
  static const _edge = 24.0;
  static const _pixelsPerSecond = 15.0;
  static const _fastest = 1200.0;

  late final _ticker = Ticker(_tick);
  Duration _last = Duration.zero;
  int? _pointer;
  Offset _at = Offset.zero;
  TextSelection _before = const TextSelection.collapsed(offset: -1);

  /// The end that follows the pointer; null until a drag changed the selection.
  bool? _movesBase;

  void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent) {
      _stop();
      _pointer = event.pointer;
      _before = selection();
    } else if (event.pointer != _pointer) {
      return;
    } else if (event is PointerMoveEvent) {
      _at = event.position;
      // After the field and its handles have seen this move.
      SchedulerBinding.instance.addPostFrameCallback((_) => _moved());
      SchedulerBinding.instance.ensureVisualUpdate();
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _stop();
    }
  }

  void _moved() {
    if (_pointer == null) return;
    final now = selection();
    if (now != _before) {
      _movesBase =
          now.baseOffset != _before.baseOffset &&
          now.extentOffset == _before.extentOffset;
      _before = now;
    }
    if (_movesBase != null && !now.isCollapsed && _speed() != 0) {
      if (!_ticker.isActive) {
        _last = Duration.zero;
        _ticker.start();
      }
    } else {
      _ticker.stop();
    }
  }

  /// Pixels per second, below zero towards the start of the page.
  double _speed() {
    final box = _box;
    if (box == null || !box.attached) return 0;
    final y = box.globalToLocal(_at).dy;
    final past = y < _edge
        ? y - _edge
        : y > box.size.height - _edge
        ? y - (box.size.height - _edge)
        : 0.0;
    return (past * _pixelsPerSecond).clamp(-_fastest, _fastest);
  }

  void _tick(Duration elapsed) {
    final seconds =
        (elapsed - _last).inMicroseconds / Duration.microsecondsPerSecond;
    _last = elapsed;
    final controller = scroll();
    final box = _box;
    final speed = _speed();
    if (speed == 0 || box == null || !(controller?.hasClients ?? false)) {
      _ticker.stop();
      return;
    }
    final position = controller!.position;
    final target = (position.pixels + speed * seconds).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (target != position.pixels) position.jumpTo(target);
    // The page moves in this frame's layout; the text under the pointer is
    // known after it.
    SchedulerBinding.instance.addPostFrameCallback((_) => _follow());
  }

  void _follow() {
    final movesBase = _movesBase;
    final box = _box;
    if (_pointer == null || movesBase == null || box == null) return;
    if (!box.attached) return;
    final local = box.globalToLocal(_at);
    final offset = offsetAt(
      box.localToGlobal(
        Offset(local.dx, local.dy.clamp(1.0, box.size.height - 1)),
      ),
    );
    if (offset == null) return;
    final now = selection();
    final next = movesBase
        ? now.copyWith(baseOffset: offset)
        : now.copyWith(extentOffset: offset);
    if (next == now || next.isCollapsed) return;
    _before = next;
    select(next);
  }

  void _stop() {
    _pointer = null;
    _movesBase = null;
    _ticker.stop();
  }

  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    _pointer = null;
    _ticker.dispose();
  }
}
