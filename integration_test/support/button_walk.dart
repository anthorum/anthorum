// Presses every button of a running Flutter app from inside it: no adb, no
// screen dumps. A page is opened again by playing back the presses that lead
// to it, so a way that does not work costs a second and not a restart.
// The app under test is given as a [WalkApp]; every_button_test.dart has ours.
// The rules for "the same page" and "the same button" are those of
// tool/persona_audit/explorer.py, so the two lists can be compared.
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the walk needs to know about the app.
abstract class WalkApp {
  /// Starts the app on untouched data and waits until it can be used.
  Future<void> start(WidgetController tester);

  /// Back to the first page without a restart. False when that did not work.
  Future<bool> home(WidgetController tester);

  /// False when a press took the test data away (another vault, none).
  bool get healthy => true;

  /// The names of the page classes on screen, outermost first.
  List<String> pages(WidgetController tester) => const [];

  /// True for a page that lists the user's own things (notes, tasks): a few
  /// of them are pressed. Elsewhere each row can do something else.
  bool listsContent(String kind) => false;

  /// Null when the text just typed is where it belongs, else what is wrong.
  Future<String?> typed(
    WidgetController tester,
    EditableTextState field,
    String text,
  ) async => null;

  /// Results that a press alone doesn't show, checked before the walk:
  /// what it is, and what is wrong or null.
  Future<Map<String, String?>> check(ButtonWalk walk) async => const {};

  /// What the app asked the system for since the last call (a browser, a file
  /// picker). The test answers those itself, so nothing leaves the app.
  List<String> takeOutside() => const [];
}

enum Press { tap, long, type }

final _volatile = RegExp(
  r'\b(?:january|february|march|april|may|june|july|august|september|october'
  r'|november|december|monday|tuesday|wednesday|thursday|friday|saturday'
  r'|sunday|jan|feb|mar|apr|jun|jul|aug|sep|oct|nov|dec|mon|tue|wed|thu|fri'
  r'|sat|sun)\b|\d+',
  caseSensitive: false,
);

String _plain(String text) {
  final one = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return one.length > 60 ? one.substring(0, 60).trim() : one;
}

/// One thing on screen that can be pressed or typed into.
class WalkTarget {
  WalkTarget(this.label, this.rect, this.can, {required this.row});

  final String label;
  final Rect rect;
  final Set<Press> can;

  /// As wide as the window: a list row, usually content.
  final bool row;

  bool get field => can.contains(Press.type);

  /// The same button on any page.
  late final String name =
      '${field ? 'field' : 'button'}|${label.replaceAll(_volatile, '#')}';

  /// The same button on this page.
  late final String key = '$name|${rect.center.dx ~/ 60}';

  /// Rows of one list look alike.
  late final String shape =
      '${rect.left ~/ 30}|${rect.width ~/ 30}|${rect.height ~/ 30}';
}

typedef WalkStep = (String key, Press how);

class WalkPage {
  WalkPage(this.name, this.kind, this.base, this.controls, this.path);

  final String name;

  /// Page classes, selected tabs and the title of a sheet or dialog.
  final String kind;

  /// [kind] without what is selected: another filter or day is the same page,
  /// as long as most of its buttons are the same.
  final String base;
  final Set<String> controls;

  /// The buttons of each part seen by scrolling: a board further to the right
  /// is still this page.
  late final views = [controls];

  /// The presses that lead here from the first page.
  final List<WalkStep> path;

  /// Every target seen here: label by step.
  final seen = <WalkStep, String>{};
  final done = <WalkStep, String>{};

  /// What the rows of each shape did.
  final rows = <String, List<String>>{};
  var visits = 0;
}

class _Screen {
  _Screen(this.targets, this.kind, this.base, this.controls, this.content);

  final List<WalkTarget> targets;
  final String kind;
  final String base;
  final Set<String> controls;
  final String content;
}

class ButtonWalk {
  ButtonWalk(
    this.tester,
    this.app, {
    required this.log,
    this.limit,
    this.repeats = false,
    this.checkFirst = true,
    this.starts = const [],
    this.finished = const {},
    this.rowsPerList = 3,
    this.maxDepth = 8,
  });

  final WidgetController tester;
  final WalkApp app;

  /// One JSON line per event, written before and after every press: when the
  /// app dies, the last line names the button.
  final void Function(String line) log;

  /// Null: until nothing is left.
  final Duration? limit;

  /// Run [WalkApp.check] before the walk; not again after a crash.
  final bool checkFirst;

  /// Press a known button (a tab, Search) on every page again.
  final bool repeats;

  /// Open these pages directly (their presses, from the log of an earlier
  /// run) instead of starting at the first page: after a fix, only what the
  /// fix changed.
  final List<List<WalkStep>> starts;

  /// Presses of an earlier run, `page kind, tab, key, tab, how`.
  final Set<String> finished;
  final int rowsPerList;
  final int maxDepth;

  final pages = <WalkPage>[];
  final errors = <Map<String, Object?>>[];
  final classes = <String>{};
  final checks = <String, String?>{};
  final _queue = Queue<WalkPage>();
  final _results = <(String, Press), List<String>>{};

  /// What the things in content lists did, by page class and shape.
  final _content = <String, List<String>>{};
  final _clock = Stopwatch();
  var presses = 0;
  var replays = 0;
  var restarts = 0;
  var _texts = 0;
  var _where = 'start';

  bool get _timeUp => limit != null && _clock.elapsed >= limit!;

  static String id(String kind, WalkStep step) =>
      '$kind\t${step.$1}\t${step.$2.name}';

  /// Runs in its own error zone: a failed background job of the app is written
  /// down with the press before it, and the walk goes on.
  Future<Map<String, Object?>> run() async {
    final end = Completer<Map<String, Object?>>();
    final before = FlutterError.onError;
    FlutterError.onError = (details) =>
        _error(details.exception, details.stack, details.context?.toString());
    runZonedGuarded(() async {
      Object? failure;
      try {
        await _walk();
      } catch (error, stack) {
        failure = error;
        _error(error, stack, 'the walk itself');
      }
      final report = _report(failure);
      log(jsonEncode({'event': 'report', ...report}));
      end.complete(report);
    }, (error, stack) => _error(error, stack, null));
    try {
      return await end.future;
    } finally {
      FlutterError.onError = before;
    }
  }

  void _error(Object error, StackTrace? stack, String? context) {
    final text = '$error'.split('\n').take(3).join(' ');
    final frames = '$stack'
        .split('\n')
        .where((line) => line.contains('package:anthorum'))
        .take(4)
        .toList();
    final known = errors.any(
      (e) => e['error'] == text && '${e['frames']}' == '$frames',
    );
    if (known) return;
    final entry = <String, Object?>{
      'after': _where,
      'error': text,
      'context': ?context,
      'frames': frames,
    };
    errors.add(entry);
    log(jsonEncode({'event': 'error', ...entry}));
  }

  Future<void> _walk() async {
    _clock.start();
    log(jsonEncode({'event': 'start', 'checks': checkFirst}));
    await app.start(tester);
    await settle();
    try {
      if (checkFirst) checks.addAll(await app.check(this));
    } catch (error, stack) {
      // A check that breaks must not cost the walk.
      checks['the checks'] = 'stopped: $error'.split('\n').first;
      _error(error, stack, 'the checks');
    }
    log(jsonEncode({'event': 'checks', 'checks': checks}));
    if (checks.isNotEmpty) await _restart();
    if (starts.isEmpty) _queue.add(_pageOf(_look(), const []));
    for (final path in starts) {
      if (await app.home(tester)) {
        await settle();
      } else {
        await _restart();
      }
      if (await _play(path)) {
        final page = _pageOf(_look(), path);
        if (!_queue.contains(page)) _queue.add(page);
      } else {
        log(jsonEncode({'event': 'unreached', 'path': _json(path)}));
      }
    }
    while (_queue.isNotEmpty && !_timeUp) {
      await _finish(_queue.removeFirst());
    }
  }

  Future<void> _restart() async {
    restarts++;
    await app.start(tester);
    await settle();
  }

  static List<List<String>> _json(List<WalkStep> path) => [
    for (final (key, how) in path) [key, how.name],
  ];

  // ---- Looking ----

  /// Waits for the frames and short file reads that a press starts.
  Future<void> settle() async {
    final binding = tester.binding;
    var quiet = 0;
    for (var i = 0; i < 40 && quiet < 3; i++) {
      await tester.pump(const Duration(milliseconds: 25));
      quiet = binding.hasScheduledFrame ? 0 : quiet + 1;
    }
  }

  _Screen _look() {
    final targets = <WalkTarget>[];
    final selected = <String>[];
    final texts = <String>[];
    final content = StringBuffer();
    final view = tester.binding.renderViews.first;
    final ratio = view.flutterView.devicePixelRatio;
    final window = Offset.zero & (view.flutterView.physicalSize / ratio);

    void visit(SemanticsNode node, Matrix4 transform, Rect clip) {
      final at = node.transform == null
          ? transform
          : transform.multiplied(node.transform!);
      final whole = MatrixUtils.transformRect(at, node.rect);
      final rect = Rect.fromLTRB(
        whole.left / ratio,
        whole.top / ratio,
        whole.right / ratio,
        whole.bottom / ratio,
      ).intersect(clip);
      if (node.isMergedIntoParent) return;
      final data = node.getSemanticsData();
      final flags = data.flagsCollection;
      if (flags.isHidden) return;
      final label = _plain(
        [
          data.label,
          data.tooltip,
          data.hint,
          if (!flags.isTextField) data.value,
        ].firstWhere((text) => text.trim().isNotEmpty, orElse: () => ''),
      );
      content.writeln(
        '$label|${data.value}|${flags.isSelected}|${flags.isChecked}'
        '|${flags.isToggled}|${flags.isExpanded}|${whole.center}',
      );
      final field = flags.isTextField && !flags.isReadOnly;
      final can = {
        if (field) Press.type,
        if (!field && data.hasAction(SemanticsAction.tap)) Press.tap,
        if (!field && data.hasAction(SemanticsAction.longPress)) Press.long,
      };
      final visible = rect.width > 4 && rect.height > 4;
      if (label.isNotEmpty && can.isEmpty) texts.add(label);
      if (flags.isSelected == Tristate.isTrue && label.isNotEmpty) {
        selected.add(label.replaceAll(_volatile, '#'));
      }
      if (can.isNotEmpty && visible && flags.isEnabled != Tristate.isFalse) {
        targets.add(
          WalkTarget(
            label,
            rect,
            can,
            row:
                rect.width > 0.85 * window.width &&
                rect.height < 0.3 * window.height,
          ),
        );
      }
      if (node.mergeAllDescendantsIntoThisNode) return;
      node.visitChildren((child) {
        visit(child, at, clip);
        return true;
      });
    }

    final root = view.owner?.semanticsOwner?.rootSemanticsNode;
    if (root != null) visit(root, Matrix4.identity(), window);

    final classesHere = app.pages(tester);
    classes.addAll(classesHere);
    final overlay = targets.any(
      (t) => const {
        'scrim',
        'dismiss',
        'dismiss menu',
        'close sheet',
      }.contains(t.label.toLowerCase()),
    );
    String kind(String selected) => [
      classesHere.join('>'),
      selected,
      if (overlay) 'over:${texts.firstOrNull?.replaceAll(_volatile, '#')}',
    ].join('|');
    return _Screen(targets, kind(selected.take(4).join(',')), kind(''), {
      for (final t in targets)
        // List rows and links in a note are content, not another page.
        if (!t.row && !t.label.contains('protected Typst')) t.name,
    }, content.toString());
  }

  WalkPage? _known(_Screen screen) {
    WalkPage? best;
    var score = 0.5;
    for (final page in pages) {
      if (page.base != screen.base) continue;
      for (final view in page.views) {
        final both = view.union(screen.controls).length;
        final same = both == 0
            ? 1.0
            : view.intersection(screen.controls).length / both;
        if (same >= score) {
          best = page;
          score = same;
        }
      }
    }
    return best;
  }

  WalkPage _pageOf(_Screen screen, List<WalkStep> path) {
    final known = _known(screen);
    if (known != null) return known;
    final page = WalkPage(
      'p${pages.length}',
      screen.kind,
      screen.base,
      screen.controls,
      path,
    );
    pages.add(page);
    log(
      jsonEncode({
        'event': 'page',
        'page': page.name,
        'kind': page.kind,
        'path': _json(path),
      }),
    );
    return page;
  }

  // ---- Pressing ----

  /// Presses the button with this name; false when it is not on screen.
  Future<bool> pressNamed(String label) async {
    final target = _look().targets
        .where((t) => t.label == label && t.can.contains(Press.tap))
        .firstOrNull;
    if (target == null) return false;
    await _press(null, target, Press.tap);
    return true;
  }

  /// Types into the largest field on screen: null, or what went wrong.
  Future<String?> typeInField() async {
    final fields = _look().targets.where((t) => t.field).toList()
      ..sort((a, b) => _area(b).compareTo(_area(a)));
    if (fields.isEmpty) return 'no field on screen';
    _where = 'check: typing';
    final result = await _type(fields.first, check: true);
    return result == 'typed' ? null : result;
  }

  static double _area(WalkTarget t) => t.rect.width * t.rect.height;

  /// Pressed after everything else on a page, because the page may be gone.
  static final _ends = RegExp(
    r'^(delete|remove|disconnect|move to|forget|reset)\b',
    caseSensitive: false,
  );

  /// What a press did, without the tab or title of the page it opened.
  static String _sort(String result) => result.split('|').first;

  List<String> _things(WalkPage page, WalkTarget t, Press how) =>
      _content['${_sort(page.kind)}|${t.shape}|${how.name}'] ??= [];

  /// The next press on this page: taps, then typing, which changes the page,
  /// then what deletes it.
  (WalkTarget, Press)? _next(WalkPage page, _Screen screen) {
    for (final t in screen.targets) {
      for (final how in t.can) {
        page.seen.putIfAbsent((t.key, how), () => t.label);
      }
    }
    for (final (how, last) in [
      for (final how in Press.values) (how, false),
      (Press.tap, true),
    ]) {
      for (final t in screen.targets) {
        if (how == Press.tap && _ends.hasMatch(t.label) != last) continue;
        final step = (t.key, how);
        if (!t.can.contains(how) || page.done.containsKey(step)) continue;
        if (finished.contains(id(page.base, step))) {
          page.done[step] = 'earlier run';
          continue;
        }
        // Without a name nobody can tell whether it is the same button.
        final before = t.label.isEmpty
            ? const <String>[]
            : _results[(t.name, how)] ?? const <String>[];
        if (!repeats &&
            before.length >= 2 &&
            _sort(before.last) == _sort(before.first)) {
          page.done[step] = 'same as elsewhere';
          continue;
        }
        if (app.listsContent(page.kind)) {
          final things = _things(page, t, how);
          final old = things.length - 3;
          if (old >= 2 &&
              things.skip(old).every(things.take(old).toSet().contains)) {
            page.done[step] = 'row like the others';
            continue;
          }
        }
        // Rows that all open the same kind of page are content; a settings
        // list, where each row does something else, is pressed row by row.
        final rows = page.rows['${t.shape}|${how.name}'] ?? const <String>[];
        if (t.row &&
            (rows.length >= 30 ||
                rows.length >= rowsPerList &&
                    rows.first.startsWith('->') &&
                    rows.toSet().length == 1)) {
          page.done[step] = 'row like the others';
          continue;
        }
        return (t, how);
      }
    }
    return null;
  }

  Future<void> _finish(WalkPage page) async {
    page.visits++;
    if (!await _open(page)) {
      _leave(page);
      return;
    }
    var screen = _look();
    var scrolls = 0;
    while (!_timeUp) {
      final next = _next(page, screen);
      if (next == null) {
        if (scrolls++ >= 25 || !await _scroll()) return;
        screen = _look();
        if (screen.base == page.base && _known(screen) == null) {
          page.views.add(screen.controls);
        }
        continue;
      }
      final (target, how) = next;
      final step = (target.key, how);
      final result = await _press(page, target, how);
      page.done[step] = result;
      final after = _look();
      final to = _known(after);
      var outcome = result;
      if (result.isEmpty) {
        outcome = !identical(to, page)
            ? '-> ${after.kind}'
            : after.content == screen.content
            ? 'no change'
            : 'changed in place';
      }
      final outside = app.takeOutside();
      if (outside.isNotEmpty) {
        outcome = '$outcome; asked for ${outside.join(', ')}';
      }
      page.done[step] = outcome;
      (_results[(target.name, how)] ??= []).add(outcome);
      if (app.listsContent(page.kind)) {
        _things(page, target, how).add(_sort(outcome));
      }
      if (target.row) {
        (page.rows['${target.shape}|${how.name}'] ??= []).add(outcome);
      }
      log(
        jsonEncode({
          'event': 'done',
          'id': id(page.base, step),
          'page': page.name,
          'label': target.label,
          'how': how.name,
          'result': outcome,
          'ms': _clock.elapsedMilliseconds,
        }),
      );
      if (!app.healthy) {
        await _restart();
        if (!await _open(page)) return _leave(page);
        scrolls = 0;
      } else if (!identical(to, page)) {
        // A new page is done while it is open: the way back to it may be gone
        // later (a day that was unfolded, a note that was deleted).
        if (to == null && page.path.length < maxDepth) {
          await _finish(_pageOf(after, [...page.path, step]));
        }
        if (!await _onward(page)) {
          await _back();
          if (!await _open(page)) return _leave(page);
        }
        scrolls = 0;
      }
      screen = _look();
    }
  }

  /// A page that could not be opened again is tried once more at the end.
  void _leave(WalkPage page) {
    log(jsonEncode({'event': 'unreached', 'page': page.name}));
    if (page.visits < 2) _queue.add(page);
  }

  Future<String> _press(WalkPage? page, WalkTarget target, Press how) async {
    _where = '${page?.kind ?? 'way'}: ${target.label} (${how.name})';
    if (page != null) {
      presses++;
      log(
        jsonEncode({
          'event': 'press',
          'id': id(page.base, (target.key, how)),
          'label': target.label,
          'ms': _clock.elapsedMilliseconds,
        }),
      );
    }
    var result = '';
    switch (how) {
      case Press.tap:
        await tester.tapAt(target.rect.center);
      case Press.long:
        await tester.longPressAt(target.rect.center);
      case Press.type:
        result = await _type(target, check: page != null);
    }
    await settle();
    return result;
  }

  EditableTextState? _focused() {
    for (final element in find.byType(EditableText).evaluate()) {
      final state = (element as StatefulElement).state as EditableTextState;
      if (state.widget.focusNode.hasFocus) return state;
    }
    return null;
  }

  /// Taps the field, types the way the phone's keyboard does, and selects a
  /// word, so that the formatting buttons come up and are pressed next.
  Future<String> _type(WalkTarget target, {required bool check}) async {
    await tester.tapAt(target.rect.center);
    await settle();
    final field = _focused();
    if (field == null) return 'PROBLEM: no focus after a tap';
    final old = field.widget.controller.text;
    final number =
        field.widget.keyboardType.index == TextInputType.number.index;
    final text = number ? '${7 + _texts++ % 90}' : 'Tea with Lena ${++_texts}';
    final whole = old.isEmpty || number ? text : '$old $text';
    field.updateEditingValue(
      TextEditingValue(
        text: whole,
        selection: TextSelection.collapsed(offset: whole.length),
      ),
    );
    await settle();
    if (!field.mounted) return 'the field closed after typing';
    final now = field.widget.controller.text;
    if (!now.contains(text)) return 'PROBLEM: the text was not taken';
    final wrong = check ? await app.typed(tester, field, text) : null;
    if (field.mounted && !number) {
      final value = field.widget.controller.value;
      final start = value.text.lastIndexOf(text);
      if (start >= 0) {
        field.updateEditingValue(
          value.copyWith(
            selection: TextSelection(
              baseOffset: start,
              extentOffset: start + 3,
            ),
            composing: TextRange.empty,
          ),
        );
      }
    }
    return wrong == null ? 'typed' : 'PROBLEM: $wrong';
  }

  // ---- Moving ----

  Future<void> _back() async {
    await tester.binding.handlePopRoute();
    await settle();
    app.takeOutside();
  }

  /// Opens [page] from a page on the way to it, when one is on screen.
  Future<bool> _onward(WalkPage page) async {
    final here = _known(_look());
    if (here == null) return false;
    if (identical(here, page)) return true;
    final done = here.path.length;
    if (done >= page.path.length) return false;
    for (var i = 0; i < done; i++) {
      if (here.path[i] != page.path[i]) return false;
    }
    return await _play(page.path.sublist(done)) &&
        identical(_known(_look()), page);
  }

  /// Opens [page] by playing back its presses: first from the first page,
  /// then on a fresh start.
  Future<bool> _open(WalkPage page) async {
    if (app.healthy && await _onward(page)) return true;
    for (var attempt = 0; attempt < 2; attempt++) {
      replays++;
      if (attempt > 0 || !app.healthy || !await app.home(tester)) {
        await _restart();
      }
      await settle();
      if (await _play(page.path) && identical(_known(_look()), page)) {
        return true;
      }
    }
    return false;
  }

  Future<bool> _play(List<WalkStep> path) async {
    for (final (key, how) in path) {
      WalkTarget? target;
      for (var i = 0; i < 25 && target == null; i++) {
        target = _look().targets.where((t) => t.key == key).firstOrNull;
        if (target == null && !await _scroll()) break;
      }
      if (target == null) return false;
      await _press(null, target, how);
      app.takeOutside();
    }
    return true;
  }

  /// One step on in the first list on screen that is not at its end yet.
  Future<bool> _scroll() async {
    for (final element in find.byType(Scrollable).hitTestable().evaluate()) {
      final position =
          ((element as StatefulElement).state as ScrollableState).position;
      if (!position.hasContentDimensions || !position.hasPixels) continue;
      if (element.findAncestorWidgetOfExactType<EditableText>() != null) {
        continue;
      }
      if (position.pixels >= position.maxScrollExtent - 1) continue;
      position.jumpTo(
        (position.pixels + 0.8 * position.viewportDimension).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
      await settle();
      return true;
    }
    return false;
  }

  // ---- Report ----

  Map<String, Object?> _report(Object? failure) {
    bool pressed(String result) =>
        !const {'same as elsewhere', 'row like the others'}.contains(result);
    final all = <String>{};
    final hit = <String>{};
    final problems = <String>[];
    final missing = <String>[];
    final alike = <String, String>{};
    for (final page in pages) {
      for (final MapEntry(key: step, value: label) in page.seen.entries) {
        final name =
            '${step.$1.substring(0, step.$1.lastIndexOf('|'))}'
            '|${step.$2.name}';
        all.add(name);
        final result = page.done[step];
        if (result == null) {
          missing.add('${page.kind}: $label (${step.$2.name})');
        } else if (pressed(result)) {
          hit.add(name);
        } else {
          alike[name] = '${page.kind}: $label (${step.$2.name}): $result';
        }
        if (result != null && result.startsWith('PROBLEM')) {
          problems.add('${page.kind}: $label: $result');
        }
      }
    }
    return {
      'finished': failure == null && !_timeUp && _queue.isEmpty,
      'seconds': _clock.elapsed.inSeconds,
      'presses': presses,
      'replays': replays,
      'restarts': restarts,
      'pages': pages.length,
      'buttons': all.length,
      'pressed': hit.length,
      'pageClasses': classes.toList()..sort(),
      'unreached': [
        for (final page in pages)
          if (page.visits > 0 && page.done.isEmpty) '${page.name} ${page.kind}',
      ],
      'missing': missing,
      // Never pressed anywhere, only something that looks the same.
      'alike': [
        for (final MapEntry(key: name, value: text) in alike.entries)
          if (!hit.contains(name)) text,
      ],
      'checks': checks,
      'problems': [
        for (final MapEntry(key: what, value: wrong) in checks.entries)
          if (wrong != null) 'CHECK $what: $wrong',
        ...problems,
      ],
      'errors': errors,
    };
  }
}
