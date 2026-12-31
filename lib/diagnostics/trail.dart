// Feature: vaults
import 'dart:collection';

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'report_text.dart';

/// The last screens and buttons before something went wrong. It holds names
/// from our code only (classes and icon numbers), never a label: the label of a
/// row is the name of a page.
class Trail {
  static const longest = 40;

  final _steps = ListQueue<Map<String, Object?>>();
  String _screen = '';

  List<Map<String, Object?>> get steps => List.of(_steps);

  void add(String category, String message) {
    _steps.add({
      'timestamp': DateTime.now().millisecondsSinceEpoch / 1000,
      'category': category,
      'message': message,
    });
    if (_steps.length > longest) _steps.removeFirst();
  }

  void clear() {
    _steps.clear();
    _screen = '';
  }

  /// Notes what is at [position]; false when nothing there can be pressed.
  bool pressed(Offset position, int viewId) {
    final path = _widgetsAt(position, viewId);
    // A button is built of smaller things that can be pressed: name the button.
    var at = path.lastIndexWhere(_button);
    if (at < 0) at = path.lastIndexWhere(_pressable);
    if (at < 0) return false;
    final screen = _screenOf(path);
    if (screen != _screen && screen.isNotEmpty) {
      _screen = screen;
      add('screen', screen);
    }
    final view = RendererBinding.instance.renderViews.firstWhere(
      (view) => view.flutterView.viewId == viewId,
    );
    final size = view.size;
    int tenth(double part, double whole) => (part * 10 / whole).floor();
    final icon = path.whereType<Icon>().lastOrNull?.icon?.codePoint;
    final within = path
        .take(at)
        .where(_ours)
        .map(typeName)
        .where((name) => name != screen)
        .lastOrNull;
    add(
      'press',
      [
        typeName(path[at]),
        if (icon != null) 'icon ${icon.toRadixString(16)}',
        if (within != null) 'in $within',
        // Tells two buttons with text apart: tenths of the window.
        'at ${tenth(position.dx, size.width)},${tenth(position.dy, size.height)}',
      ].join(' '),
    );
    return true;
  }
}

bool _pressable(Widget widget) =>
    _button(widget) ||
    widget is InkResponse ||
    widget is EditableText ||
    widget is GestureDetector && widget.onTap != null;

bool _button(Widget widget) =>
    widget is ButtonStyleButton ||
    widget is IconButton ||
    widget is ListTile ||
    widget is Switch ||
    widget is Checkbox ||
    widget is ChoiceChip ||
    widget is FilterChip ||
    widget is ActionChip ||
    widget is PopupMenuItem ||
    widget is FloatingActionButton ||
    widget is NavigationDestination;

/// The first widget of ours in the newest route on the way down.
String _screenOf(List<Widget> path) {
  final route = path.lastIndexWhere((w) => typeName(w) == '_ModalScope');
  return path.skip(route + 1).where(_ours).map(typeName).firstOrNull ?? '';
}

bool _ours(Widget widget) =>
    (widget is StatelessWidget || widget is StatefulWidget) &&
    !_pressable(widget) &&
    !typeName(widget).startsWith('_') &&
    !_flutters.contains(typeName(widget));

// Widgets of Flutter that stand between ours. One that is missing here only
// makes a step less clear.
const _flutters = {
  'Actions',
  'AnimatedBuilder',
  'AnimatedContainer',
  'AnimatedDefaultTextStyle',
  'AnimatedOpacity',
  'AnimatedPadding',
  'AnimatedPhysicalModel',
  'AnimatedSize',
  'AnimatedSwitcher',
  'AnimatedTheme',
  'AppBar',
  'AutomaticKeepAlive',
  'BottomSheet',
  'Builder',
  'Card',
  'Container',
  'CupertinoTheme',
  'InheritedCupertinoTheme',
  'CustomScrollView',
  'OverlayPortal',
  'StretchEffect',
  'SliverFillRemaining',
  'SliverPadding',
  'Listener',
  'MouseRegion',
  'PageView',
  'TabBarView',
  'Hero',
  'ReorderableListView',
  'SelectionArea',
  'SelectableRegion',
  'DefaultSelectionStyle',
  'DefaultTextEditingShortcuts',
  'Dismissible',
  'DisplayFeatureSubScreen',
  'Drawer',
  'DualTransitionBuilder',
  'Focus',
  'FocusScope',
  'FocusTraversalGroup',
  'FadeTransition',
  'FutureBuilder',
  'GestureDetector',
  'GlowingOverscrollIndicator',
  'HeroControllerScope',
  'IconTheme',
  'Ink',
  'InkWell',
  'KeepAlive',
  'KeyedSubtree',
  'LayoutBuilder',
  'ListBody',
  'ListView',
  'ListenableBuilder',
  'Material',
  'MaterialApp',
  'MatrixTransition',
  'MergeSemantics',
  'NavigationToolbar',
  'Navigator',
  'NotificationListener',
  'Overlay',
  'PageStorage',
  'PopScope',
  'PositionedDirectional',
  'PrimaryScrollController',
  'RawGestureDetector',
  'RawScrollbar',
  'RestorationScope',
  'RootRestorationScope',
  'SafeArea',
  'Scaffold',
  'ScaffoldMessenger',
  'ScaleTransition',
  'ScrollConfiguration',
  'ScrollNotificationObserver',
  'Scrollable',
  'Scrollbar',
  'Semantics',
  'Shortcuts',
  'SingleChildScrollView',
  'SizeTransition',
  'SlideTransition',
  'SliverList',
  'StatefulBuilder',
  'StreamBuilder',
  'StretchingOverscrollIndicator',
  'TapRegionSurface',
  'Theme',
  'TickerMode',
  'Tooltip',
  'UndoHistory',
  'ValueListenableBuilder',
  'View',
  'Visibility',
  'WidgetsApp',
  'RawView',
  'RootWidget',
  'SharedAppData',
  'ShortcutRegistrar',
  'DefaultTextStyleTransition',
  'RawTooltip',
  'RawMaterialButton',
  'IconButtonTheme',
  'Expansible',
};

/// Every widget from the root down to what a touch at [position] meets.
List<Widget> _widgetsAt(Offset position, int viewId) {
  final result = HitTestResult();
  RendererBinding.instance.hitTestInView(result, position, viewId);
  // With all that is around them: some, such as a transform, let a touch
  // through without a word.
  final hit = <RenderObject>{};
  for (final entry in result.path) {
    if (entry.target case final RenderObject target) {
      RenderObject? object = target;
      while (object != null && hit.add(object)) {
        object = object.parent;
      }
    }
  }
  final path = <Widget>[];
  bool walk(Element element) {
    if (element is RenderObjectElement && !hit.contains(element.renderObject)) {
      return false;
    }
    path.add(element.widget);
    var deeper = false;
    element.visitChildElements((child) {
      if (!deeper) deeper = walk(child);
    });
    // Without a render object of its own under the finger it is no part of it.
    if (!deeper && element is! RenderObjectElement) {
      path.removeLast();
      return false;
    }
    return true;
  }

  final root = WidgetsBinding.instance.rootElement;
  if (root != null) walk(root);
  return path;
}
