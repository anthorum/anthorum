import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// Calls [onShown] once, when a part of [child] is really on the screen: a
/// lazy list also builds what is below the visible part. A row that is built
/// anew reports again: the caller keeps what it already logged.
class OnShown extends StatefulWidget {
  const OnShown({
    super.key,
    required this.id,
    required this.onShown,
    required this.child,
  });

  /// A new value is a new thing to report.
  final Object id;
  final VoidCallback? onShown;
  final Widget child;

  @override
  State<OnShown> createState() => _OnShownState();
}

class _OnShownState extends State<OnShown> {
  bool _done = false;
  bool _waiting = false;

  @override
  void initState() {
    super.initState();
    _watch();
  }

  @override
  void didUpdateWidget(covariant OnShown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) _done = false;
    _watch();
  }

  // Looks again after every later frame until seen. This asks for no frame of
  // its own: nothing moves on screen without one.
  void _watch() {
    if (_waiting || _done || widget.onShown == null) return;
    _waiting = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _waiting = false;
      if (!mounted || _done) return;
      if (_onScreen()) {
        _done = true;
        widget.onShown?.call();
      } else {
        _watch();
      }
    });
  }

  bool _onScreen() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    // Under a sheet, a menu or another page.
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    Rect area(RenderBox of) => MatrixUtils.transformRect(
      of.getTransformTo(null),
      Offset.zero & of.size,
    );
    var visible = area(box).intersect(Offset.zero & MediaQuery.sizeOf(context));
    for (var node = box.parent; node != null; node = node.parent) {
      if (node is RenderAbstractViewport && node is RenderBox) {
        visible = visible.intersect(area(node as RenderBox));
      }
    }
    return visible.width > 0 && visible.height > 0;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
