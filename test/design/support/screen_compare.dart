import 'dart:convert';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/constants.dart';

import 'frame_digest.dart';

class ScreenCompare {
  const ScreenCompare({
    required this.missing,
    required this.styleMismatches,
    required this.colorMismatches,
    required this.driftUsed,
  });
  final List<String> missing; // frame texts not found in order on the screen
  final List<String>
  styleMismatches; // 'Header: labelSmall' (frame style, text does not have that size)
  final List<String> colorMismatches; // 'Header: onSurfaceVariant'
  final List<String> driftUsed; // texts skipped because they are in knownDrift
  bool get ok =>
      missing.isEmpty && styleMismatches.isEmpty && colorMismatches.isEmpty;
  @override
  String toString() =>
      'missing=$missing style=$styleMismatches color=$colorMismatches';
}

// Palette name in a frame spec -> the colour of that role in a scheme.
final _palette = <String, Color Function(ColorScheme)>{
  'primary': (s) => s.primary,
  'onPrimary': (s) => s.onPrimary,
  'primaryContainer': (s) => s.primaryContainer,
  'onPrimaryContainer': (s) => s.onPrimaryContainer,
  'secondary': (s) => s.secondary,
  'onSecondary': (s) => s.onSecondary,
  'secondaryContainer': (s) => s.secondaryContainer,
  'onSecondaryContainer': (s) => s.onSecondaryContainer,
  'tertiary': (s) => s.tertiary,
  'onTertiary': (s) => s.onTertiary,
  'tertiaryContainer': (s) => s.tertiaryContainer,
  'onTertiaryContainer': (s) => s.onTertiaryContainer,
  'error': (s) => s.error,
  'onError': (s) => s.onError,
  'errorContainer': (s) => s.errorContainer,
  'onErrorContainer': (s) => s.onErrorContainer,
  'surface': (s) => s.surface,
  'onSurface': (s) => s.onSurface,
  'onSurfaceVariant': (s) => s.onSurfaceVariant,
  'surfaceContainerLowest': (s) => s.surfaceContainerLowest,
  'surfaceContainerLow': (s) => s.surfaceContainerLow,
  'surfaceContainer': (s) => s.surfaceContainer,
  'surfaceContainerHigh': (s) => s.surfaceContainerHigh,
  'surfaceContainerHighest': (s) => s.surfaceContainerHighest,
  'outline': (s) => s.outline,
  'outlineVariant': (s) => s.outlineVariant,
  'inverseSurface': (s) => s.inverseSurface,
  'onInverseSurface': (s) => s.onInverseSurface,
  'inversePrimary': (s) => s.inversePrimary,
  'scrim': (s) => s.scrim,
  'shadow': (s) => s.shadow,
  'warning': warningColor,
};

/// [scrolled] is a lazy list whose built but scrolled-out children count too.
ScreenCompare compareScreen(
  WidgetTester tester,
  FrameDigest digest, {
  Brightness brightness = Brightness.light,
  Set<String> knownDrift = const {},
  Set<String> unordered = const {},
  Finder? scrolled,
}) {
  final scheme = anthorumColorScheme(brightness);
  final found =
      {
        ...tester.elementList(find.byType(RichText)),
        ...tester.elementList(find.byType(EditableText)),
        if (scrolled != null)
          ...tester.elementList(
            find.descendant(
              of: scrolled,
              matching: find.byType(RichText, skipOffstage: false),
              skipOffstage: false,
            ),
          ),
      }.toList()..sort((a, b) {
        final pa = tester.getTopLeft(
          find.byElementPredicate((e) => e == a, skipOffstage: false),
        );
        final pb = tester.getTopLeft(
          find.byElementPredicate((e) => e == b, skipOffstage: false),
        );
        return pa.dy != pb.dy ? pa.dy.compareTo(pb.dy) : pa.dx.compareTo(pb.dx);
      });
  bool isOverlay(Element element) {
    final route = ModalRoute.of(element);
    if (route != null && !route.isFirst) return true;
    var overlay = false;
    element.visitAncestorElements((ancestor) {
      final widget = ancestor.widget;
      if (widget is SnackBar ||
          widget is PopupMenuItem ||
          widget is MenuItemButton ||
          widget.key == const ValueKey('library-new') ||
          widget.key == const ValueKey('record-side-panel')) {
        overlay = true;
        return false;
      }
      return true;
    });
    return overlay;
  }

  final screen = <(InlineSpan, Rect)>[], overlay = <(InlineSpan, Rect)>[];
  for (final element in found) {
    final box = tester.getRect(
      find.byElementPredicate((e) => e == element, skipOffstage: false),
    );
    final widget = element.widget;
    final span = widget is EditableText
        ? TextSpan(text: widget.controller.text, style: widget.style)
        : (widget as RichText).text;
    (isOverlay(element) ? overlay : screen).add((span, box));
  }
  _dumpForReview(tester, brightness, [...screen, ...overlay]);
  // Canvas-painted labels exist only in a painter's semanticsBuilder (a modal hides them from the
  // semantics tree, so read the painters directly). Their order and style are not checked.
  final canvas = <String>{};
  for (final element in tester.elementList(find.byType(CustomPaint))) {
    final box = element.renderObject;
    if (box is! RenderCustomPaint || !box.hasSize) continue;
    for (final node
        in box.painter?.semanticsBuilder?.call(box.size) ??
            const <CustomPainterSemantics>[]) {
      final label = node.properties.label?.trim() ?? '';
      if (label.isNotEmpty) canvas.add(label);
    }
  }
  final missing = <String>[],
      style = <String>[],
      color = <String>[],
      drift = <String>[];
  void compare(List<FrameText> texts, List<(InlineSpan, Rect)> screen) {
    var next = 0;
    for (final t in texts) {
      if (knownDrift.contains(t.text)) {
        drift.add(t.text);
        continue;
      }
      final token = t.style == null ? null : kTypeTokens[t.style];
      if (t.style != null && token == null)
        throw ArgumentError('unknown text style ${t.style}');
      final role = t.color == null ? null : _palette[t.color];
      if (t.color != null && role == null)
        throw ArgumentError('unknown palette name ${t.color}');
      final loose = unordered.contains(t.text);
      var at = screen.indexWhere(
        (s) =>
            s.$1.toPlainText() == t.text ||
            (t.prefix && s.$1.toPlainText().startsWith('${t.text} · ')),
        loose ? 0 : next,
      );
      if (at < 0) {
        // A title and its count are two texts whose boxes share a line.
        for (var i = next; i < screen.length && at < 0; i++) {
          for (var j = i + 1; j < screen.length; j++) {
            if (screen[i].$2.top < screen[j].$2.bottom &&
                screen[j].$2.top < screen[i].$2.bottom &&
                screen[i].$1.toPlainText() + screen[j].$1.toPlainText() ==
                    t.text) {
              at = i;
              break;
            }
          }
        }
      }
      if (at < 0 && canvas.contains(t.text)) continue;
      if (at < 0) {
        missing.add(t.text);
        continue;
      }
      if (!loose) next = at + 1;
      final spanStyle = screen[at].$1.style;
      if (token != null && spanStyle?.fontSize != token.size)
        style.add('${t.text}: ${t.style}');
      if (role != null &&
          spanStyle?.color?.toARGB32() != role(scheme).toARGB32()) {
        color.add('${t.text}: ${t.color}');
      }
    }
  }

  compare(digest.texts, screen);
  compare(digest.overlayTexts, overlay);
  return ScreenCompare(
    missing: missing,
    styleMismatches: style,
    colorMismatches: color,
    driftUsed: drift,
  );
}

/// REVIEW_DUMP_DIR set: writes the rendered screen (texts and tappable areas with their bounds,
/// in logical pixels) as `<dir>/<test name>_<light|dark>.json`, the hierarchy format of
/// tool/persona_audit/local_review.py, so the role reviewers read the real widgets of every
/// framed screen without a phone (tool/persona_audit/frames_round.py, owner 2026-12-21).
void _dumpForReview(
  WidgetTester tester,
  Brightness brightness,
  List<(InlineSpan, Rect)> texts,
) {
  final dir = Platform.environment['REVIEW_DUMP_DIR'];
  if (dir == null || dir.isEmpty) return;
  String bounds(Rect r) =>
      '[${r.left.round()},${r.top.round()}][${r.right.round()},${r.bottom.round()}]';
  final children = <Map<String, Object>>[
    for (final (span, rect) in texts)
      if (span.toPlainText().trim().isNotEmpty)
        {
          'attributes': {
            'text': span.toPlainText(),
            'bounds': bounds(rect),
            'class': 'Text',
          },
        },
  ];
  final tappable = find.byWidgetPredicate(
    (w) =>
        (w is InkWell && (w.onTap != null || w.onLongPress != null)) ||
        (w is IconButton && w.onPressed != null) ||
        (w is ButtonStyleButton && w.onPressed != null),
  );
  for (final element in tester.elementList(tappable)) {
    final box = element.renderObject;
    if (box is! RenderBox || !box.hasSize || !box.attached) continue;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final widget = element.widget;
    final label = widget is IconButton ? (widget.tooltip ?? '') : '';
    children.add({
      'attributes': {
        'text': label,
        'bounds': bounds(rect),
        'clickable': 'true',
        'class': widget.runtimeType.toString(),
      },
    });
  }
  final name = tester.testDescription
      .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')
      .toLowerCase();
  final file = File('$dir/${name}_${brightness.name}.json')
    ..parent.createSync(recursive: true);
  file.writeAsStringSync(
    jsonEncode({'attributes': <String, String>{}, 'children': children}),
  );
  // Flutter's own accessibility guidelines (androidTapTargetGuideline, labeledTapTargetGuideline):
  // the semantics tree is switched on and flushed here, so they run on the screen as rendered.
  final a11y = StringBuffer();
  final handle = tester.ensureSemantics();
  try {
    tester.binding.rootPipelineOwner.flushSemantics();
    for (final (id, guideline) in [
      ('tap-target', androidTapTargetGuideline),
      ('label', labeledTapTargetGuideline),
    ]) {
      final result = guideline.evaluate(tester);
      // evaluate is synchronous for these two (textContrastGuideline needs an awaited screenshot,
      // which this synchronous helper, shared by 80 frame tests, cannot do)
      if (result is Evaluation && !result.passed) {
        for (final line
            in result.reason!.split('\n').where((l) => l.trim().isNotEmpty)) {
          a11y.writeln(
            jsonEncode({
              'screen': '${name}_${brightness.name}',
              'check': id,
              'element': line.trim(),
            }),
          );
        }
      }
    }
  } finally {
    handle.dispose();
  }
  if (a11y.isNotEmpty)
    File(
      '$dir/a11y.jsonl',
    ).writeAsStringSync(a11y.toString(), mode: FileMode.append);
}
