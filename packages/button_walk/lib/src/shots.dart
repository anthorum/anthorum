// A picture of every new page of the walk, its elements, and the faults that
// code can measure on it, in light, dark and with large text.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'walk.dart';

/// Flutter's barriers behind a sheet, dialog or menu: not elements of the page.
const _barriers = {'scrim', 'dismiss', 'dismiss menu', 'close sheet'};

/// "No" only as an answer, not as in "No date".
final _leaves = RegExp(
  r'^((close|cancel|done|back|not now|skip|later)\b|no($|,| thanks))',
  caseSensitive: false,
);

/// A search that found nothing. "No matches in Notes" names a filter: not meant.
final _noMatch = RegExp(
  r'^(no (matches|results)( found)?|nothing (found|matches))[.!]?$',
  caseSensitive: false,
);

/// Wider than this, the words of a row and its switch lie too far apart.
const _farRow = 1000;

final _switches = RegExp(r'^(Switch|Checkbox|Radio|\w*Button)$');

/// Icons are text in a font of their own.
final _icons = RegExp(
  '[\uE000-\uF8FF\uFFFC\u{F0000}-\u{10FFFD}\\s]',
  unicode: true,
);

typedef _Element = ({
  String label,
  String role,
  Rect rect,
  bool selected,
  bool enabled,
  bool link,
});

typedef _Fault = ({String check, int? element, String label, String what});

/// The sheet, dialog or menu on top.
typedef _Surface = ({String kind, Element root, Rect rect});

typedef _Seen = ({
  List<_Element> elements,
  List<_Fault> faults,
  ui.Image image,
});

class Shots {
  Shots(
    this.tester,
    this.folder, {
    this.pageClasses = const {},
    this.pixels = 2,
    void Function(String line)? log,
  }) : log = log ?? ((_) {});

  /// Of a saved picture, per logical one. Measuring is always at two.
  final double pixels;

  final WidgetTester tester;
  final Directory folder;

  /// Page classes named like a sheet or dialog are measured as one.
  final Set<String> pageClasses;
  final void Function(String line) log;

  bool _fonts = false;

  /// Writes one line of shots.jsonl and its picture. Never throws.
  Future<void> take({
    required String page,
    required String kind,
    required bool overlay,
  }) async {
    void failed(Object error) => log(
      jsonEncode({
        'event': 'shot-error',
        'page': page,
        'error': '$error'.split('\n').first,
      }),
    );
    // What the app says while it is photographed is not the walk's to report.
    final before = FlutterError.onError;
    FlutterError.onError = (details) {
      // An overflow is measured below.
      if (!'${details.exception}'.contains('overflowed by')) {
        failed(details.exception);
      }
    };
    try {
      await loadFonts();
      await _take(page, kind, overlay);
    } catch (error) {
      failed(error);
    } finally {
      FlutterError.onError = before;
    }
  }

  /// Without a phone text is drawn as boxes until real fonts are loaded.
  Future<void> loadFonts() async {
    // Not by the binding: a walk without a phone may use the live one too.
    if (_fonts || !Platform.environment.containsKey('FLUTTER_TEST')) return;
    _fonts = true;
    await tester.runAsync(() async {
      final sdk = File(Platform.resolvedExecutable).parent.parent.parent.path;
      final fonts = Directory('$sdk/material_fonts');
      Future<ByteData> file(String name) async =>
          ByteData.sublistView(File('${fonts.path}/$name').readAsBytesSync());
      if (fonts.existsSync()) {
        for (final family in const [
          'Roboto',
          'CupertinoSystemText',
          'CupertinoSystemDisplay',
          '.AppleSystemUIFont',
          'monospace',
        ]) {
          final loader = FontLoader(family);
          for (final weight in const ['Regular', 'Medium', 'Bold', 'Italic']) {
            loader.addFont(file('Roboto-$weight.ttf'));
          }
          await loader.load();
        }
        await (FontLoader(
          'MaterialIcons',
        )..addFont(file('MaterialIcons-Regular.otf'))).load();
      }
      // The app's own fonts.
      final List<Object?> manifest;
      try {
        manifest =
            jsonDecode(await rootBundle.loadString('FontManifest.json'))
                as List;
      } on FlutterError {
        return; // an app without assets
      }
      for (final entry in manifest.cast<Map<String, Object?>>()) {
        final loader = FontLoader(entry['family']! as String);
        for (final font in (entry['fonts']! as List).cast<Map>()) {
          loader.addFont(rootBundle.load(font['asset'] as String));
        }
        await loader.load();
      }
    });
    await settleFrames(tester);
  }

  /// The number of the last picture; read from the file once.
  int? _last;

  /// A run can start again: ids go on.
  static int _lastIn(File lines) {
    if (!lines.existsSync()) return 0;
    return RegExp(r'^\{"id":"s(\d+)"', multiLine: true)
        .allMatches(lines.readAsStringSync())
        .fold(0, (last, match) => math.max(last, int.parse(match[1]!)));
  }

  Future<void> _take(String page, String kind, bool overlay) async {
    folder.createSync(recursive: true);
    final lines = File('${folder.path}/shots.jsonl');
    final last = _last = (_last ?? _lastIn(lines)) + 1;
    final id = 's${'$last'.padLeft(3, '0')}';

    final base = await _look();
    await _write(base.image, '$id.png');
    final measured = [for (final fault in base.faults) _json(fault, 'base')];
    final known = {for (final f in base.faults) '${f.check}|${f.label}'};
    final pictures = <String, String>{};
    final dispatcher = tester.platformDispatcher;
    final brightness = dispatcher.platformBrightness;
    final scale = dispatcher.textScaleFactor;
    // How to set each variant, and how to put back what was there.
    final variants = <String, (VoidCallback, VoidCallback)>{
      'dark': (
        () => dispatcher.platformBrightnessTestValue = ui.Brightness.dark,
        () {
          dispatcher.clearPlatformBrightnessTestValue();
          if (dispatcher.platformBrightness != brightness) {
            dispatcher.platformBrightnessTestValue = brightness;
          }
        },
      ),
      'large': (
        () => dispatcher.textScaleFactorTestValue = 1.5,
        () {
          dispatcher.clearTextScaleFactorTestValue();
          if (dispatcher.textScaleFactor != scale) {
            dispatcher.textScaleFactorTestValue = scale;
          }
        },
      ),
    };
    for (final MapEntry(key: variant, value: (set, reset))
        in variants.entries) {
      final places = [
        for (final (position, _) in _scrollables()) (position, position.pixels),
      ];
      final _Seen seen;
      try {
        set();
        await settleFrames(tester);
        seen = await _look();
      } finally {
        reset();
        await settleFrames(tester);
        for (final (position, pixels) in places) {
          if (position.hasPixels && position.pixels != pixels) {
            position.jumpTo(pixels);
          }
        }
        await settleFrames(tester);
      }
      // An open menu keeps the colours it was opened with.
      final fresh = [
        for (final f in seen.faults)
          if (!known.contains('${f.check}|${f.label}') &&
              !(variant == 'dark' &&
                  _surface()?.kind == 'menu' &&
                  f.check == 'M-CONTRAST'))
            f,
      ];
      if (fresh.isEmpty) {
        seen.image.dispose();
      } else {
        // Its element numbers are those of the variant's own picture.
        pictures[variant] = '$id-$variant.png';
        await _write(seen.image, pictures[variant]!);
        measured.addAll([for (final f in fresh) _json(f, variant)]);
      }
      if (!listEquals(_places(_elements()), _places(base.elements))) {
        log(
          jsonEncode({
            'event': 'shot-changed',
            'page': page,
            'variant': variant,
          }),
        );
      }
    }

    final window = _window;
    final line = {
      'id': id,
      'page': page,
      'kind': kind,
      'picture': '$id.png',
      'width': window.width.round(),
      'height': window.height.round(),
      'platform': _phone ? 'phone' : 'desktop',
      'overlay': overlay,
      'elements': [
        for (final (i, e) in base.elements.indexed)
          {
            'n': i + 1,
            'label': e.label,
            'role': e.role,
            'x': e.rect.left.round(),
            'y': e.rect.top.round(),
            'w': e.rect.width.round(),
            'h': e.rect.height.round(),
            'selected': e.selected,
            'enabled': e.enabled,
          },
      ],
      'measured': measured,
      if (pictures.isNotEmpty) 'pictures': pictures,
    };
    lines.writeAsStringSync(
      '${jsonEncode(line)}\n',
      mode: FileMode.append,
      flush: true,
    );
  }

  static Map<String, Object?> _json(_Fault fault, String variant) => {
    'check': fault.check,
    'element': ?fault.element,
    'label': fault.label,
    'what': fault.what,
    'variant': variant,
  };

  static List<String> _places(List<_Element> elements) => [
    for (final e in elements) '${e.label}|${e.rect}',
  ];

  bool get _phone =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  Size get _window {
    final view = tester.binding.renderViews.first.flutterView;
    return view.physicalSize / view.devicePixelRatio;
  }

  /// Only the picture of what is on screen, as [name] in the folder.
  Future<void> picture(String name) async {
    folder.createSync(recursive: true);
    await _write(_image(), name);
  }

  /// The written words that a person sees, and where: what lies behind a sheet,
  /// is scrolled away or is only a picture is left out.
  List<(String, Rect)> words() {
    final root = tester.binding.rootElement;
    if (root == null) return const [];
    final covered = _covers();
    final found = <(String, Rect)>[];
    _onstage(root, (element) {
      if (element is! RenderObjectElement) return;
      final box = element.renderObject;
      final text = switch (box) {
        RenderParagraph() => box.text.toPlainText(),
        RenderEditable(:final text?) => text.toPlainText(),
        _ => '',
      };
      final said = text
          .replaceAll(_icons, ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (said.isEmpty) return;
      final rect = _seenRect(box)?.intersect(Offset.zero & _window);
      if (rect == null || rect.width < 3 || rect.height < 3) return;
      if (!covered(box, rect)) found.add((said, rect));
    });
    return found;
  }

  ui.Image _image() {
    final view = tester.binding.renderViews.first;
    final ratio = view.flutterView.devicePixelRatio;
    // Not `debugLayer`: a phone's test app is not a debug build.
    // ignore: invalid_use_of_protected_member
    final layer = view.layer! as OffsetLayer;
    return layer.toImageSync(
      Offset.zero & view.flutterView.physicalSize,
      pixelRatio: 2 / ratio,
    );
  }

  /// The elements and faults of what is on screen, and its picture at two
  /// pixels per logical one.
  Future<_Seen> _look() async {
    final image = _image();
    final data = await tester.runAsync(image.toByteData);
    final elements = _elements();
    return (
      elements: elements,
      faults: _measure(elements, data!, image.width, image.height),
      image: image,
    );
  }

  Future<void> _write(ui.Image image, String name) async {
    if (pixels != 2) image = _scaled(image, pixels / 2);
    await tester.runAsync(() async {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(
        '${folder.path}/$name',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
    });
    image.dispose();
  }

  static ui.Image _scaled(ui.Image image, double by) {
    final width = (image.width * by).round();
    final height = (image.height * by).round();
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawImageRect(
      image,
      Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
      Offset.zero & Size(width.toDouble(), height.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    final small = picture.toImageSync(width, height);
    picture.dispose();
    image.dispose();
    return small;
  }

  List<_Element> _elements() {
    final found = <_Element>[];
    final width = _window.width;
    readSemantics(tester, (node, data, label, rect, _) {
      final flags = data.flagsCollection;
      final tap =
          data.hasAction(SemanticsAction.tap) ||
          data.hasAction(SemanticsAction.longPress);
      // Selectable text calls itself a read-only field: it is a text.
      final shown = flags.isTextField && flags.isReadOnly;
      if (shown && data.value.trim().isNotEmpty) {
        label = data.value.trim().replaceAll(RegExp(r'\s+'), ' ');
      }
      final role = shown
          ? 'text'
          : flags.isTextField
          ? 'field'
          : flags.isButton || tap
          ? 'button'
          : flags.isHeader
          ? 'header'
          : flags.isImage
          ? 'image'
          : 'text';
      if (rect.width <= 1 || rect.height <= 1) return;
      if (label.isEmpty && (role == 'text' || role == 'header')) return;
      if (_barriers.contains(label.toLowerCase()) && rect.width > width * 0.9) {
        return;
      }
      found.add((
        label: label,
        role: role,
        rect: rect,
        selected: flags.isSelected == ui.Tristate.isTrue,
        enabled: flags.isEnabled != ui.Tristate.isFalse,
        link: flags.isLink,
      ));
    });
    return found;
  }

  static void _onstage(Element root, void Function(Element element) see) {
    see(root);
    root.debugVisitOnstageChildren((child) => _onstage(child, see));
  }

  static Rect? _rect(RenderObject? box) =>
      box is RenderBox && box.attached && box.hasSize
      ? MatrixUtils.transformRect(
          box.getTransformTo(null),
          Offset.zero & box.size,
        )
      : null;

  static bool _card(RenderObject? box) =>
      box is RenderPhysicalModel || box is RenderPhysicalShape;

  /// By names: the app's Material widgets may come from another package.
  _Surface? _surface() {
    _Surface? top;
    void see(Element element) {
      final name = '${element.widget.runtimeType}'.split('<').first;
      final menu = const {
        'PopupMenuItem',
        'CheckedPopupMenuItem',
        'MenuItemButton',
      }.contains(name);
      final dropdown = name == '_DropdownMenu';
      final page =
          pageClasses.contains(name) &&
          (name.endsWith('Sheet') || name.endsWith('Dialog'));
      if (!menu &&
          !dropdown &&
          !page &&
          name != 'BottomSheet' &&
          name != 'Dialog') {
        return;
      }
      // The card that is seen: a dialog's own widget fills the window.
      Element? card;
      if (menu) {
        element.visitAncestorElements((a) {
          if (!_card(a.renderObject)) return true;
          card = a;
          return false;
        });
      } else if (!dropdown) {
        // A dropdown menu paints its own card and is its size.
        void find(Element e) {
          if (card != null) return;
          if (_card(e.renderObject)) {
            card = e;
          } else {
            e.visitChildren(find);
          }
        }

        find(element);
      }
      final rect = _rect((card ?? element).renderObject);
      if (rect == null) return;
      final kind = menu || dropdown
          ? 'menu'
          : name.endsWith('Sheet')
          ? 'sheet'
          : 'dialog';
      top = (kind: kind, root: card ?? element, rect: rect);
    }

    final root = tester.binding.rootElement;
    if (root != null) _onstage(root, see);
    return top;
  }

  /// The lists on screen, or in [from], and their places.
  List<(ScrollPosition, Rect)> _scrollables([Element? from]) {
    final found = <(ScrollPosition, Rect)>[];
    final root = from ?? tester.binding.rootElement;
    if (root == null) return found;
    _onstage(root, (element) {
      if (element is! StatefulElement || element.state is! ScrollableState) {
        return;
      }
      final position = (element.state as ScrollableState).position;
      final rect = _rect(element.renderObject);
      if (rect != null && position.hasPixels && position.hasContentDimensions) {
        found.add((position, rect));
      }
    });
    return found;
  }

  List<_Fault> _measure(
    List<_Element> elements,
    ByteData pixels,
    int width,
    int height,
  ) {
    final faults = <_Fault>[];
    void fault(String check, int? element, String label, String what) {
      if (faults.any((f) => f.check == check && f.label == label)) return;
      faults.add((check: check, element: element, label: label, what: what));
    }

    final window = Offset.zero & _window;
    final lists = _scrollables();
    // Part of it is scrolled out of its list: its size says nothing.
    bool cutOff(Rect rect) => lists.any((entry) {
      final (position, view) = entry;
      if (!view.inflate(1).contains(rect.center)) return false;
      final down = position.axis == Axis.vertical;
      final start = down ? rect.top - view.top : rect.left - view.left;
      final end = down ? view.bottom - rect.bottom : view.right - rect.right;
      return start < 0.5 && position.extentBefore > 0 ||
          end < 0.5 && position.extentAfter > 0;
    });

    final least = _phone ? 48.0 : 24.0;
    for (final (i, e) in elements.indexed) {
      if (e.role != 'button' && e.role != 'field') continue;
      final name = e.label.isEmpty ? '${e.role} ${i + 1}' : e.label;
      if (e.label.isEmpty) fault('M-NAME', i + 1, name, 'no name');
      if (!e.enabled || e.link || cutOff(e.rect)) continue;
      if (e.rect.width < least - 0.01 || e.rect.height < least - 0.01) {
        final size = '${e.rect.width.round()}x${e.rect.height.round()}';
        fault('M-SIZE', i + 1, name, '$size, under ${least.round()}');
      }
    }

    /// The smallest element around a place.
    int? at(Offset point) {
      int? best;
      for (final (i, e) in elements.indexed) {
        if (e.rect.contains(point) &&
            (best == null || _area(e.rect) < _area(elements[best - 1].rect))) {
          best = i + 1;
        }
      }
      return best;
    }

    final surface = _surface();
    final covered = _covers();
    void see(Element element) {
      if (element is! RenderObjectElement) return;
      final box = element.renderObject;
      if (box is! RenderBox) return;
      final rect = _rect(box);
      if (rect == null || rect.isEmpty || !rect.overlaps(window)) return;
      // Its pixels are those of what lies over it.
      if (covered(box, rect)) return;
      // It says so itself, as in Flutter's inspector.
      if (box.toStringShort().contains('OVERFLOWING')) {
        final text = _textIn(element);
        fault(
          'M-OVERFLOW',
          at(rect.center),
          text.isEmpty ? '${box.runtimeType}' : text,
          'does not fit in its place',
        );
      }
      if (box is! RenderParagraph) return;
      final text = box.text.toPlainText().replaceAll(RegExp(r'\s+'), ' ');
      if (text.replaceAll(_icons, '').isEmpty) return;
      final n = at(rect.intersect(window).center);
      if (n == null) return;
      final label = text.length > 60 ? text.substring(0, 60) : text;
      // A map that can be moved cuts nothing off for good.
      var interactive = false;
      element.visitAncestorElements((ancestor) {
        if (ancestor.widget is InteractiveViewer) interactive = true;
        return !interactive;
      });
      if (!interactive &&
          (box.didExceedMaxLines ||
              !box.softWrap &&
                  box.getMaxIntrinsicWidth(double.infinity) >
                      box.size.width + 0.5 ||
              _clipped(box, rect))) {
        fault('M-CUT', n, label, 'text is cut');
      }
      // Contrast, from the pixels of the picture.
      if (!elements[n - 1].enabled ||
          !window.inflate(0.5).contains(rect.topLeft) ||
          !window.inflate(0.5).contains(rect.bottomRight) ||
          cutOff(rect) ||
          _outsideClip(box, _written(box, rect))) {
        return;
      }
      // Only where the words are: in a wide paragraph they are too few to see.
      final ratio = _contrast(pixels, width, height, _written(box, rect));
      final style = box.text.style;
      final size = box.textScaler.scale(style?.fontSize ?? 14);
      final bold = (style?.fontWeight?.value ?? 400) >= 700;
      final needed = size >= 18 || bold && size >= 14 ? 3.0 : 4.5;
      if (ratio != null && ratio < needed - 0.01) {
        final what = 'contrast ${ratio.toStringAsFixed(1)}, needs $needed';
        fault('M-CONTRAST', n, label, what);
      }
    }

    // Under a sheet or dialog the page is dimmed: only what is on top.
    final root = surface?.root ?? tester.binding.rootElement;
    if (root != null) {
      _onstage(root, see);
      _unasked(root, elements, fault);
      _farApart(root, fault);
    }

    if (surface == null) return faults;
    final (:kind, root: top, :rect) = surface;
    if (kind == 'menu') {
      var entries = 0;
      _onstage(top, (e) {
        final name = '${e.widget.runtimeType}'.split('<').first;
        if (name.endsWith('PopupMenuItem') ||
            name == 'MenuItemButton' ||
            name == '_DropdownMenuItemButton') {
          entries++;
        }
      });
      // Only the menu's own lists, not those of the page behind it.
      final scrolls = _scrollables(
        top,
      ).any((entry) => entry.$1.maxScrollExtent > 0.5);
      if (entries > 10) {
        fault('M-MENU', null, kind, '$entries entries');
      } else if (scrolls ||
          rect.top < -0.5 ||
          rect.bottom > window.bottom + 0.5) {
        fault('M-MENU', null, kind, 'cut by the window');
      }
    } else if (!elements.any(
      (e) =>
          e.role == 'button' &&
          rect.inflate(1).contains(e.rect.center) &&
          _leaves.hasMatch(e.label),
    )) {
      fault('M-CLOSE', null, kind, 'no Close, Cancel, Done or Back');
    }
    final widest = switch (kind) {
      'sheet' => 640,
      'dialog' => 560,
      _ => 280,
    };
    // The list of a field is as wide as the field.
    var dropdown = false;
    _onstage(top, (e) {
      final name = '${e.widget.runtimeType}'.split('<').first;
      if (name == '_DropdownMenu' || name == 'DropdownMenu') dropdown = true;
    });
    if (!dropdown && rect.width > widest + 0.5) {
      fault('M-WIDE', null, kind, '${rect.width.round()} wide, over $widest');
    }
    return faults;
  }

  /// A page that says a search found nothing before anything was asked.
  void _unasked(
    Element root,
    List<_Element> elements,
    void Function(String, int?, String, String) fault,
  ) {
    var fields = 0, asked = false;
    _onstage(root, (e) {
      final widget = e.widget;
      if (widget is EditableText) {
        fields++;
        if (widget.controller.text.trim().isNotEmpty) asked = true;
      } else if ('${widget.runtimeType}' == 'RawChip' &&
          (widget as dynamic).selected == true) {
        asked = true; // a filter is on
      }
    });
    if (fields == 0 || asked) return;
    for (final (i, e) in elements.indexed) {
      if (_noMatch.hasMatch(e.label)) {
        fault('M-UNASKED', i + 1, e.label, 'nothing was searched yet');
      }
    }
  }

  /// A row as wide as a big window, with its switch or button at the other end.
  void _farApart(
    Element root,
    void Function(String, int?, String, String) fault,
  ) => _onstage(root, (e) {
    if ('${e.widget.runtimeType}' != 'ListTile') return;
    final rect = _rect(e.renderObject);
    if (rect == null || rect.width <= _farRow) return;
    var control = false;
    _onstage(e, (inner) {
      final name = '${inner.widget.runtimeType}'.split('<').first;
      if (_switches.hasMatch(name)) {
        final place = _rect(inner.renderObject);
        if (place != null && place.left > rect.center.dx) control = true;
      }
    });
    if (!control) return;
    fault(
      'M-FAR',
      null,
      _textIn(e),
      'its control is at the far end of a row ${rect.width.round()} wide, '
          'over $_farRow',
    );
  });

  static double _area(Rect r) => r.width * r.height;

  /// Whether an opaque box that is painted later lies on [box] at [rect].
  bool Function(RenderObject box, Rect rect) _covers() {
    // The element tree is in the order of painting.
    final order = <RenderObject, int>{};
    final covers = <(int, RenderObject, Rect)>[];
    final root = tester.binding.rootElement;
    if (root != null) {
      _onstage(root, (element) {
        if (element is! RenderObjectElement) return;
        final box = element.renderObject;
        final at = order[box] = order.length;
        if (!_opaque(element.widget, box)) return;
        final rect = _seenRect(box);
        if (rect != null) covers.add((at, box, rect));
      });
    }
    return (box, rect) => covers.any((cover) {
      final (at, over, place) = cover;
      if (at <= (order[box] ?? at) || !place.overlaps(rect.deflate(1))) {
        return false;
      }
      for (var up = over.parent; up != null; up = up.parent) {
        if (up == box) return false; // its own child
      }
      return true;
    });
  }

  static bool _opaque(Widget widget, RenderObject box) {
    if (widget is ColoredBox) return widget.color.a == 1;
    if (box is RenderPhysicalModel) return box.color.a == 1;
    if (box is RenderPhysicalShape) return box.color.a == 1;
    if (box is! RenderDecoratedBox ||
        box.position != DecorationPosition.background) {
      return false;
    }
    final decoration = box.decoration;
    return decoration is BoxDecoration && decoration.color?.a == 1;
  }

  /// What of [box] is seen: inside its lists and clips, and not faded.
  static Rect? _seenRect(RenderObject box) {
    var rect = _rect(box);
    for (var up = box.parent; up != null && rect != null; up = up.parent) {
      if (up is RenderOpacity && up.opacity < 1 ||
          up is RenderAnimatedOpacity && up.opacity.value < 1) {
        return null;
      }
      if (up is RenderAbstractViewport ||
          up is RenderClipRect ||
          up is RenderClipRRect) {
        final clip = _rect(up);
        if (clip != null) rect = rect.intersect(clip);
      }
    }
    return rect == null || rect.width <= 0 || rect.height <= 0 ? null : rect;
  }

  static String _textIn(Element root) {
    var found = '';
    _onstage(root, (e) {
      if (found.isEmpty && e.renderObject is RenderParagraph) {
        found = (e.renderObject! as RenderParagraph).text
            .toPlainText()
            .replaceAll(_icons, ' ')
            .trim();
      }
    });
    return found;
  }

  /// The part of [rect] that the text of [box] takes.
  static Rect _written(RenderParagraph box, Rect rect) {
    final lines = box.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: box.text.toPlainText().length),
    );
    if (lines.isEmpty) return rect;
    final words = lines
        .map((line) => line.toRect())
        .reduce((a, b) => a.expandToInclude(b));
    return MatrixUtils.transformRect(
      box.getTransformTo(null),
      words,
    ).intersect(rect);
  }

  /// Partly behind the edge of a list or another clip: other pixels are there.
  static bool _outsideClip(RenderBox box, Rect rect) {
    RenderObject child = box;
    for (var up = box.parent; up != null; child = up, up = up.parent) {
      final clip = up.describeApproximatePaintClip(child);
      if (clip == null) continue;
      final transform = up.getTransformTo(null);
      final bounds = MatrixUtils.transformRect(transform, clip).inflate(0.5);
      if (!bounds.contains(rect.topLeft) ||
          !bounds.contains(rect.bottomRight)) {
        return true;
      }
    }
    return false;
  }

  /// Wider than a clip around it. A list that scrolls sideways does not count.
  static bool _clipped(RenderBox box, Rect rect) {
    for (var up = box.parent; up != null; up = up.parent) {
      if (up is RenderAbstractViewport) return false;
      if (up is RenderClipRect || up is RenderClipRRect) {
        final clip = _rect(up);
        if (clip != null &&
            (rect.left < clip.left - 1 || rect.right > clip.right + 1)) {
          return true;
        }
      }
    }
    return false;
  }

  /// Between the colour most of [rect] has and the one that stands out most
  /// from it (not a single pixel of a smooth edge).
  static double? _contrast(ByteData data, int width, int height, Rect rect) {
    final counts = <int, int>{};
    var total = 0;
    final right = math.min(width, (rect.right * 2).ceil());
    final bottom = math.min(height, (rect.bottom * 2).ceil());
    for (var y = math.max(0, (rect.top * 2).floor()); y < bottom; y++) {
      for (var x = math.max(0, (rect.left * 2).floor()); x < right; x++) {
        final rgba = data.getUint32((y * width + x) * 4);
        counts[rgba] = (counts[rgba] ?? 0) + 1;
        total++;
      }
    }
    if (total == 0) return null;
    double light(int rgba) =>
        ui.Color(0xFF000000 | rgba >> 8).computeLuminance();
    final back = light(
      counts.entries.reduce((a, b) => b.value > a.value ? b : a).key,
    );
    var best = 1.0;
    for (final MapEntry(key: color, value: count) in counts.entries) {
      if (count < math.max(3, total * 0.005)) continue;
      final own = light(color);
      best = math.max(
        best,
        (math.max(own, back) + 0.05) / (math.min(own, back) + 0.05),
      );
    }
    return best;
  }
}
