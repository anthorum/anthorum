import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../constants.dart';

/// From this window width (Material 3 "expanded") a short choice opens next to
/// what was pressed instead of at the bottom edge.
const kPopoverMinWindow = 840.0;

/// Remembers where the person last pressed, so a popover can open there.
///
/// [install] runs once at the start of the app. Without it, or when nothing
/// was pressed just now (a sheet the app opens by itself), [anchor] is null
/// and the caller shows a bottom sheet.
abstract final class PopoverAnchor {
  /// How long after a press what opens still belongs to it: long enough for a
  /// file read in between.
  static const _fresh = Duration(seconds: 2);

  static bool _installed = false;
  static Offset? _pressed;
  static final _sincePress = Stopwatch();
  static final _sinceKey = Stopwatch();

  static void install() {
    if (_installed) return;
    _installed = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute((event) {
      if (event is! PointerDownEvent && event is! PointerUpEvent) return;
      _pressed = event.position;
      _restart(_sincePress);
    });
    HardwareKeyboard.instance.addHandler((event) {
      if (event is KeyDownEvent) _restart(_sinceKey);
      return false;
    });
  }

  static void _restart(Stopwatch watch) => watch
    ..reset()
    ..start();

  static bool _recent(Stopwatch watch) =>
      watch.isRunning && watch.elapsed < _fresh;

  /// The pressed point, or the focused control after a key press.
  static Rect? anchor() {
    final byKey =
        _recent(_sinceKey) &&
        (!_recent(_sincePress) || _sinceKey.elapsed < _sincePress.elapsed);
    if (byKey) {
      final focus = FocusManager.instance.primaryFocus;
      if (focus?.context?.findRenderObject() case RenderBox(
        attached: true,
        hasSize: true,
      )) {
        return focus!.rect;
      }
    }
    final pressed = _pressed;
    return pressed != null && _recent(_sincePress)
        ? Rect.fromCenter(center: pressed, width: 0, height: 0)
        : null;
  }
}

/// Tells content that it is shown in a popover, not in a bottom sheet.
class PopoverScope extends InheritedWidget {
  const PopoverScope({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PopoverScope>() != null;

  @override
  bool updateShouldNotify(PopoverScope oldWidget) => false;
}

/// Shows [builder] in a small surface next to [anchor]. The page behind stays
/// bright and visible; a press outside or Escape closes it.
Future<T?> showPopover<T>(
  BuildContext context, {
  required Rect anchor,
  required WidgetBuilder builder,
  required double width,
}) {
  final navigator = Navigator.of(context);
  return navigator.push(
    _PopoverRoute<T>(
      anchor: anchor,
      width: width,
      builder: builder,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
    ),
  );
}

class _PopoverRoute<T> extends PopupRoute<T> {
  _PopoverRoute({
    required this.anchor,
    required this.width,
    required this.builder,
    required this.barrierLabel,
    required this.themes,
  });

  final Rect anchor;
  final double width;
  final WidgetBuilder builder;
  final CapturedThemes themes;

  @override
  final String barrierLabel;
  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  Duration get transitionDuration => kDurationShort3;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final media = MediaQuery.of(context);
    return CustomSingleChildLayout(
      delegate: _BesideAnchor(
        anchor: anchor,
        width: width,
        padding: media.padding + media.viewInsets,
      ),
      child: themes.wrap(
        Semantics(
          scopesRoute: true,
          explicitChildNodes: true,
          child: Material(
            elevation: kElevation2,
            color: Theme.of(context).colorScheme.surfaceContainer,
            borderRadius: BorderRadius.circular(kRadiusMedium),
            clipBehavior: Clip.antiAlias,
            child: PopoverScope(child: Builder(builder: builder)),
          ),
        ),
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => FadeTransition(
    opacity: CurvedAnimation(parent: animation, curve: kEasingStandard),
    child: child,
  );
}

/// Below the anchor in the upper half of the window, above it in the lower
/// half, and always inside the window.
class _BesideAnchor extends SingleChildLayoutDelegate {
  _BesideAnchor({
    required this.anchor,
    required this.width,
    required this.padding,
  });

  final Rect anchor;
  final double width;
  final EdgeInsets padding;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final room = constraints.deflate(padding + const EdgeInsets.all(kSpace8));
    final fit = math.min(width, room.maxWidth);
    return BoxConstraints(
      minWidth: fit,
      maxWidth: fit,
      maxHeight: room.maxHeight,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final below = anchor.center.dy < size.height / 2;
    final y = below
        ? anchor.bottom + kSpace8
        : anchor.top - kSpace8 - childSize.height;
    // From the anchor towards the middle of the window.
    final x = anchor.center.dx < size.width / 2
        ? anchor.left
        : anchor.right - childSize.width;
    double inside(double at, double low, double high) =>
        at.clamp(low, math.max(low, high));
    return Offset(
      inside(
        x,
        padding.left + kSpace8,
        size.width - padding.right - kSpace8 - childSize.width,
      ),
      inside(
        y,
        padding.top + kSpace8,
        size.height - padding.bottom - kSpace8 - childSize.height,
      ),
    );
  }

  @override
  bool shouldRelayout(_BesideAnchor old) =>
      anchor != old.anchor || width != old.width || padding != old.padding;
}
