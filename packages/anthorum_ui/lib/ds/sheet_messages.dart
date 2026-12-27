import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// Shows the messages of `showSnack` and `showError` above an open sheet too.
///
/// Flutter draws a snackbar in the page below, where the sheet hides it, so a
/// button of a sheet that only says something seemed to do nothing. While a
/// sheet is open, the app's one [ScaffoldMessenger] draws the same message once
/// more, above everything. Give the app one of these as a navigator observer
/// and [wrap] the navigator with it.
class SheetMessages extends NavigatorObserver {
  final _sheets = <Route<dynamic>>{};
  final _open = ValueNotifier(false);

  Widget wrap(Widget child) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      ValueListenableBuilder(
        valueListenable: _open,
        builder: (context, open, _) => open
            ? _SheetNavigator(
                navigator: navigator,
                child: const _MessageLayer(
                  child: Scaffold(backgroundColor: Colors.transparent),
                ),
              )
            : const SizedBox.shrink(),
      ),
    ],
  );

  /// The navigator below a message that this drew: no navigator is around it.
  static NavigatorState? navigatorOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_SheetNavigator>()?.navigator;

  void _changed(Route<dynamic>? gone, Route<dynamic>? came) {
    _sheets.remove(gone);
    if (came is ModalBottomSheetRoute) _sheets.add(came);
    void tell() => _open.value = _sheets.isNotEmpty;
    // A route can also change while the screen is being built.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => tell());
    } else {
      tell();
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _changed(null, route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _changed(route, null);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _changed(route, null);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _changed(oldRoute, newRoute);
}

class _SheetNavigator extends InheritedWidget {
  const _SheetNavigator({required this.navigator, required super.child});

  final NavigatorState? navigator;

  @override
  bool updateShouldNotify(_SheetNavigator old) => navigator != old.navigator;
}

/// Lets every touch through that is not on the message itself.
class _MessageLayer extends SingleChildRenderObjectWidget {
  const _MessageLayer({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMessageLayer(context);
}

class _RenderMessageLayer extends RenderProxyBox {
  _RenderMessageLayer(this._context);

  final BuildContext _context;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    RenderBox? message;
    void find(Element element) {
      if (message != null) return;
      if (element.widget is SnackBar) {
        message = element.findRenderObject() as RenderBox?;
      } else {
        element.visitChildElements(find);
      }
    }

    _context.visitChildElements(find);
    final box = message;
    if (box == null || !box.hasSize) return false;
    final shown = MatrixUtils.transformRect(
      box.getTransformTo(this),
      Offset.zero & box.size,
    );
    return shown.contains(position) &&
        super.hitTest(result, position: position);
  }
}
