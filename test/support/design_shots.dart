// ignore_for_file: depend_on_referenced_packages
// Photographs and measures what the tests open, at a phone and a Mac window size. The owner found
// a menu that filled the whole Mac window with 352 dp tiles (2026-12-23): the frame tests opened
// few menus and rendered most of them only at phone size, so no reviewer had ever seen it.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
<<<<<<< HEAD
import 'package:anthorum/widgets/ds/app_popover.dart';
=======
>>>>>>> Task form: the board's own statuses
import 'package:material_ui/material_ui.dart';

const designShotSizes = {'phone': Size(390, 844), 'mac': Size(1440, 900)};

late final String _dir;
late final Set<String> _pages;

Future<void> startDesignShots(String dir) async {
  _dir = dir;
  Directory(dir).createSync(recursive: true);
  final inventory =
      jsonDecode(File('design/screen_inventory.json').readAsStringSync())
          as Map;
  _pages = {
    ...(inventory['framed'] as Map).keys.cast<String>(),
    ...(inventory['unframed'] as Map).keys.cast<String>(),
  };
  _ShotBinding();
  final fonts =
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts';
  Future<ByteData> font(String name) async =>
      ByteData.sublistView(File('$fonts/$name').readAsBytesSync());
  for (final family in [
    'Roboto',
    'CupertinoSystemText',
    'CupertinoSystemDisplay',
    '.AppleSystemUIFont',
    'monospace',
  ]) {
    final loader = FontLoader(family);
    for (final weight in ['Regular', 'Medium', 'Bold', 'Italic']) {
      loader.addFont(font('Roboto-$weight.ttf'));
    }
    await loader.load();
  }
  await (FontLoader(
    'MaterialIcons',
  )..addFont(font('MaterialIcons-Regular.otf'))).load();
  WidgetsApp.debugAllowBannerOverride = false;
}

class _ShotBinding extends AutomatedTestWidgetsFlutterBinding {
  bool _busy = false;

  @override
  Future<void> pump([
    Duration? duration,
    EnginePhase newPhase = EnginePhase.sendSemanticsUpdate,
  ]) => TestAsyncUtils.guard<void>(() async {
    await super.pump(duration, newPhase);
    if (_busy ||
        hasScheduledFrame ||
        newPhase != EnginePhase.sendSemanticsUpdate) {
      return;
    }
    _busy = true;
    try {
      await _capture();
    } on Object catch (error) {
      File(
        '$_dir/errors.log',
      ).writeAsStringSync('$error\n', mode: FileMode.append);
    } finally {
      _busy = false;
    }
  });

  Future<void> _capture() async {
    final target = _target();
    if (target == null) return;
    final key = '${target.kind}_${target.name}'.replaceAll(
      RegExp(r'[^\p{L}0-9]+', unicode: true),
      '_',
    );
    final short = key.length > 70 ? key.substring(0, 70) : key;
    try {
      File('$_dir/$short.key').createSync(exclusive: true);
    } on FileSystemException {
      return; // another test photographed it
    }
    final view = platformDispatcher.implicitView!;
    final size = view.physicalSize, ratio = view.devicePixelRatio;
    final caught = takeException();
    for (final MapEntry(key: device, value: window)
        in designShotSizes.entries) {
      view.physicalSize = window;
      view.devicePixelRatio = 1;
      for (var i = 0; i < 4; i++) {
        await super.pump(const Duration(milliseconds: 120));
      }
      final overflow = takeException();
      final now = _target();
      if (now == null) continue;
      final image = (renderViews.first.debugLayer! as OffsetLayer).toImageSync(
        Offset.zero & window,
        pixelRatio: device == 'phone' ? 1.5 : 1,
      );
      final file = '$_dir/$short.$device.png';
      addTearDown(() async {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(file).writeAsBytesSync(bytes!.buffer.asUint8List());
      });
      File('$_dir/measures.jsonl').writeAsStringSync(
        '${jsonEncode({'shot': '$short.$device', 'kind': now.kind, 'device': device, ..._measure(now, window), if (overflow != null) 'overflow': '$overflow'.split('\n').first})}\n',
        mode: FileMode.append,
      );
    }
    view.physicalSize = size;
    view.devicePixelRatio = ratio;
    await super.pump(const Duration(milliseconds: 120));
    takeException();
    if (caught != null) {
      File(
        '$_dir/errors.log',
      ).writeAsStringSync('$short: $caught\n', mode: FileMode.append);
    }
  }
}

typedef _Target = ({String kind, String name, Element root});

/// The open menu, sheet or dialog on top; without one, the innermost inventoried page.
_Target? _target() {
  Element? popup, menu, page;
  void visit(Element e) {
    final w = e.widget;
    if (w is Offstage && w.offstage) return;
    if (w is BottomSheet ||
        w is Dialog ||
<<<<<<< HEAD
        w is PopoverScope ||
=======
>>>>>>> Task form: the board's own statuses
        w is AlertDialog ||
        w is SimpleDialog) {
      popup = e;
    }
    if (w is PopupMenuItem || w is MenuItemButton) {
      e.visitAncestorElements((a) {
        final m = a.widget;
        if (m is Material && m.type != MaterialType.transparency) {
          menu = a;
          return false;
        }
        return true;
      });
    }
    if (_pages.contains(w.runtimeType.toString())) page = e;
    e.visitChildren(visit);
  }

  final root = WidgetsBinding.instance.rootElement;
  if (root == null) return null;
  visit(root);
  final found = menu ?? popup ?? page;
  if (found == null) return null;
  final texts = _texts(found).take(3).join(' ');
  if (texts.isEmpty) return null;
  final kind = menu != null
      ? 'menu'
      : popup != null
<<<<<<< HEAD
      ? (popup!.widget is BottomSheet
                ? 'sheet'
                : popup!.widget is PopoverScope
                ? 'popover'
                : 'dialog')
=======
      ? (popup!.widget is BottomSheet ? 'sheet' : 'dialog')
>>>>>>> Task form: the board's own statuses
      : 'page';
  return (
    kind: kind,
    name: kind == 'page' ? '${page!.widget.runtimeType}' : texts,
    root: found,
  );
}

Iterable<String> _texts(Element root) sync* {
  final out = <String>[];
  void visit(Element e) {
    if (e.widget case final RichText t) {
      final s = t.text
          .toPlainText()
          .replaceAll(RegExp('[\uE000-\uF8FF\uFFFC]'), '')
          .trim();
      if (s.isNotEmpty) out.add(s);
    }
    e.visitChildren(visit);
  }

  visit(root);
  yield* out;
}

Rect? _rect(Element e) {
  final box = e.renderObject;
  if (box is! RenderBox || !box.attached || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

Map<String, Object> _measure(_Target target, Size window) {
  var surface = _rect(target.root) ?? Rect.zero;
  if (target.kind != 'page') {
    // A dialog's own element fills the window: its Material is the visible card.
    Rect? card;
    void find(Element e) {
      if (card != null) return;
      if (e.widget case final Material m
          when m.type != MaterialType.transparency) {
        card = _rect(e);
        return;
      }
      e.visitChildren(find);
    }

    find(target.root);
    surface = card ?? surface;
  }
  final tiles = <Map<String, Object>>[];
  var hiddenScroll = 0.0;
  void visit(Element e, bool inTile) {
    final w = e.widget;
    if (w is Offstage && w.offstage) return;
    if (e is StatefulElement && e.state is ScrollableState) {
      final position = (e.state as ScrollableState).position;
      if (position.hasContentDimensions &&
          position.axis == Axis.vertical &&
          position.maxScrollExtent.isFinite) {
        hiddenScroll = math.max(hiddenScroll, position.maxScrollExtent);
      }
    }
    final tile =
        !inTile &&
        ((w is InkWell && w.onTap != null) ||
            (w is ListTile && w.onTap != null) ||
            w is PopupMenuItem ||
            w is MenuItemButton);
    if (tile) {
      final rect = _rect(e);
      Rect? content;
      void inside(Element c) {
        if (c.widget is RichText ||
            c.widget is Image ||
            c.widget is Switch ||
            c.widget is Checkbox) {
          final r = _rect(c);
          if (r != null && !r.isEmpty) {
            content = content?.expandToInclude(r) ?? r;
          }
        }
        c.visitChildren(inside);
      }

      inside(e);
      if (rect != null && content != null && !rect.isEmpty) {
        tiles.add({
          'w': rect.width.round(),
          'h': rect.height.round(),
          'fill': double.parse(
            (content!.width * content!.height / (rect.width * rect.height))
                .toStringAsFixed(3),
          ),
          if (rect.bottom > window.height + 1 || rect.top < 0) 'off': true,
        });
      }
    }
    e.visitChildren((c) => visit(c, inTile || tile));
  }

  visit(target.root, false);
  final biggest = [...tiles]
    ..sort(
      (a, b) => ((b['w']! as int) * (b['h']! as int)).compareTo(
        (a['w']! as int) * (a['h']! as int),
      ),
    );
  final fills = [for (final t in tiles) t['fill']! as double]..sort();
  return {
    'title': _texts(target.root).take(4).join(' | '),
    'width': surface.width.round(),
    'height': surface.height.round(),
    'covers': double.parse(
      (surface.width * surface.height / (window.width * window.height))
          .toStringAsFixed(2),
    ),
    'targets': tiles.length,
    if (fills.isNotEmpty) 'medianFill': fills[fills.length ~/ 2],
    if (biggest.isNotEmpty)
      'biggest': '${biggest.first['w']}x${biggest.first['h']}',
    'hiddenBelow': hiddenScroll.round(),
  };
}
