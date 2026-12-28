// Presses every button of a running Flutter app from inside it: no adb, no
// screen dumps. A page is opened again by playing back the presses that lead
// to it, so a way that does not work costs a second and not a restart.
// The app under test is given as a [WalkApp].
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' show max, min;
import 'dart:ui' show Tristate;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'results.dart' show isOwn;

/// What the walk needs to know about the app.
abstract class WalkApp {
  /// Starts the app on untouched data and waits until it can be used.
  Future<void> start(WidgetController tester);

  /// Back to the first page without a restart. False when that did not work.
  Future<bool> home(WidgetController tester);

  /// False when a press took the test data away (another vault, none).
  bool get healthy => true;

  /// The page classes in the app's code, from "pages" in button_walk.json.
  Set<String> pageClasses = const {};

  /// The app's own words, from the texts in its code: a button that says one is
  /// never left out as one of many rows.
  Set<String> words = const {};

  /// The names of the page classes on screen, outermost first.
  List<String> pages(WidgetController tester) =>
      pagesOnScreen(tester, pageClasses.contains);

  /// Places that no button on the first page leads to (the login page, what a
  /// shared link opens), and how to get there.
  Map<String, Future<void> Function()> get doors => const {};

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

  /// The app's own package name: its lines of a stack trace are kept. Null:
  /// every line that is not Flutter's.
  String? get package => null;

  /// True when pages of this kind are told apart by their title (a settings
  /// page that shows any of ten groups). Not for the user's own things: each
  /// note would be a page.
  bool titleCounts(String kind) => false;

  /// True for a label that is content (a link inside a text), so that a page
  /// with other content is not another page.
  bool isContent(String label) => false;

  /// What the app asked the system for since the last call (a browser, a file
  /// picker). The test answers those itself, so nothing leaves the app.
  List<String> takeOutside() => const [];
}

enum Press { tap, long, type }

/// The classes of the widgets on screen that [isPage] knows, for
/// [WalkApp.pages]: the two innermost, because the first page is under
/// everything.
List<String> pagesOnScreen(
  WidgetController tester,
  bool Function(String name) isPage,
) {
  final found = <String>[];
  void visit(Element element) {
    final name = '${element.widget.runtimeType}';
    if (isPage(name) && !found.contains(name)) found.add(name);
    element.debugVisitOnstageChildren(visit);
  }

  tester.binding.rootElement?.visitChildren(visit);
  return found.length > 2 ? found.sublist(found.length - 2) : found;
}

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

  /// Where to press: not on a smaller button that lies in this one.
  late Offset point = rect.center;

  void keepOff(Iterable<Rect> others) {
    final inside = [
      for (final other in others)
        if (other != rect && _area(other) < _area(rect) && rect.overlaps(other))
          other,
    ];
    bool free(Offset at) => !inside.any((other) => other.contains(at));
    if (free(point)) return;
    for (final x in const [0.5, 0.3, 0.7, 0.15, 0.85]) {
      for (final y in const [0.5, 0.25, 0.75, 0.12, 0.88]) {
        final at = rect.topLeft + Offset(rect.width * x, rect.height * y);
        if (free(at)) {
          point = at;
          return;
        }
      }
    }
  }

  static double _area(Rect r) => r.width * r.height;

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

/// Waits for the frames and short file reads that a press starts.
Future<void> settleFrames(WidgetController tester) async {
  final binding = tester.binding;
  var quiet = 0;
  for (var i = 0; i < 40 && quiet < 3; i++) {
    await tester.pump(const Duration(milliseconds: 25));
    quiet = binding.hasScheduledFrame ? 0 : quiet + 1;
  }
}

/// Calls [see] for every node of the semantics tree that a screen reader gets,
/// with its name and its place: [rect] is what of it is in the window, in
/// logical pixels, [whole] all of it in physical ones.
void readSemantics(
  WidgetController tester,
  void Function(
    SemanticsNode node,
    SemanticsData data,
    String label,
    Rect rect,
    Rect whole,
  )
  see,
) {
  final view = tester.binding.renderViews.first;
  final ratio = view.flutterView.devicePixelRatio;
  final window = Offset.zero & (view.flutterView.physicalSize / ratio);

  void visit(SemanticsNode node, Matrix4 transform) {
    final at = node.transform == null
        ? transform
        : transform.multiplied(node.transform!);
    final whole = MatrixUtils.transformRect(at, node.rect);
    final rect = Rect.fromLTRB(
      whole.left / ratio,
      whole.top / ratio,
      whole.right / ratio,
      whole.bottom / ratio,
    ).intersect(window);
    if (node.isMergedIntoParent) return;
    final data = node.getSemanticsData();
    final flags = data.flagsCollection;
    if (flags.isHidden) return;
    final label = _plain(
      [
        data.label,
        data.tooltip,
        data.hint,
        // Text that can only be selected is read aloud by its value.
        if (!flags.isTextField || flags.isReadOnly) data.value,
      ].firstWhere((text) => text.trim().isNotEmpty, orElse: () => ''),
    );
    see(node, data, label, rect, whole);
    if (node.mergeAllDescendantsIntoThisNode) return;
    node.visitChildren((child) {
      visit(child, at);
      return true;
    });
  }

  final root = view.owner?.semanticsOwner?.rootSemanticsNode;
  if (root != null) visit(root, Matrix4.identity());
}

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

  /// The presses that lead here from the first page: the shortest way known.
  List<WalkStep> path;

  /// Other ways here, for when [path] no longer works.
  final others = <List<WalkStep>>[];

  /// Every target seen here: label by step.
  final seen = <WalkStep, String>{};
  final done = <WalkStep, String>{};

  /// The presses on this page that brought a button up (a tab, a filter, an
  /// unfolded part), for those that were not there when it opened.
  final behind = <String, List<WalkStep>>{};
  final keys = <String>{};

  /// How often the presses of [behind] were repeated to get to what is left.
  final tried = <String, int>{};

  /// Where a button was when a tap on it did nothing: something may have lain
  /// over it (a bar at the bottom), so it is tapped once more elsewhere.
  final still = <WalkStep, double>{};

  /// What the rows of each shape did.
  final rows = <String, List<String>>{};
  var visits = 0;

  /// Why the page did not open again when buttons were left on it.
  var lost = '';
}

class _Screen {
  _Screen(
    this.targets,
    this.kind,
    this.base,
    this.controls,
    this.content, {
    required this.page,
    required this.overlay,
  });

  /// The innermost page class on it.
  final String page;
  final bool overlay;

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
    this.maxDepth = 12,
    this.onPage,
  });

  /// Called once for each new page, while it is on screen.
  final Future<void> Function({
    required String page,
    required String kind,
    required bool overlay,
  })?
  onPage;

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

  /// A new page further away than this waits until the end: by then there may
  /// be a shorter way to it.
  final int maxDepth;

  final pages = <WalkPage>[];
  final errors = <Map<String, Object?>>[];
  final classes = <String>{};
  final checks = <String, String?>{};

  /// Buttons that a screen reader can't press or name.
  final unreadable = <String>{};

  /// Where each button was last seen, by page and key.
  final _places = <String, Rect>{};
  final _mainTabs = <String>{};
  final _queue = Queue<WalkPage>();
  final _results = <(String, Press), List<String>>{};

  /// Buttons that were pressed a second time, and those that then did nothing.
  final _twice = <String>{};
  final _dead = <String>[];

  /// What the things in content lists did, by page class and shape.
  final _content = <String, List<String>>{};
  final _clock = Stopwatch();
  var presses = 0;
  var replays = 0;
  var restarts = 0;
  var _texts = 0;
  var _where = 'start';

  /// Why the last way did not work.
  var _lost = '';

  /// With [starts] only those pages: what lies behind them comes at the end.
  late final int _depth = starts.isEmpty
      ? maxDepth
      : starts.map((path) => path.length).reduce(max);

  bool get _timeUp => limit != null && _clock.elapsed >= limit!;

  static String id(String kind, WalkStep step) =>
      '$kind\t${step.$1}\t${step.$2.name}';

  /// Runs in its own error zone: a failed background job of the app is written
  /// down with the press before it, and the walk goes on.
  Future<Map<String, Object?>> run() async {
    final end = Completer<Map<String, Object?>>();
    final before = FlutterError.onError;
    FlutterError.onError = (details) => _error(
      details.exception,
      details.stack,
      details.context?.toString(),
      widget: widgetNamed('$details'),
    );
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

  /// The widget that Flutter names in the text of an error, with its file and
  /// line: an overflow has no frames of the app.
  static String? widgetNamed(String details) =>
      RegExp(r'\S+:file://\S+\.dart:\d+').firstMatch(details)?[0];

  void _error(
    Object error,
    StackTrace? stack,
    String? context, {
    String? widget,
  }) {
    final text = '$error'.split('\n').take(3).join(' ');
    final frames = '$stack'.split('\n').where(_ours).take(4).toList();
    if (frames.isEmpty && widget != null) frames.add(widget);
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

  static final _framework = RegExp(
    r'package:(flutter|flutter_test|button_walk|test_api|stack_trace)/',
  );

  bool _ours(String line) => app.package == null
      ? line.contains('package:') && !_framework.hasMatch(line)
      : line.contains('package:${app.package}/');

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
    if (starts.isEmpty) {
      final first = _look();
      _queue.add(await _pageOf(first, const []));
      _mainTabs.addAll([
        for (final t in first.targets)
          if (_tabs.hasMatch(t.label)) t.key,
      ]);
    }
    for (final path in [
      ...starts,
      if (starts.isEmpty)
        for (final door in app.doors.keys) [('$_door$door', Press.tap)],
    ]) {
      if (await app.home(tester)) {
        await settle();
      } else {
        await _restart();
      }
      var there = await _play(path);
      if (!there) {
        await _restart();
        there = await _play(path);
      }
      if (there) {
        final page = await _pageOf(_look(), path);
        if (!_queue.contains(page)) _queue.add(page);
      } else {
        log(
          jsonEncode({'event': 'unreached', 'path': _json(path), 'why': _lost}),
        );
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
  Future<void> settle() => settleFrames(tester);

  /// What a press opens only after some work of the app: one more look, at
  /// most [_patience] long, for a button that did nothing at first.
  Future<_Screen> _late(_Screen before, [Duration patience = _patience]) async {
    var now = before;
    for (
      var waited = Duration.zero;
      waited < patience && now.content == before.content;
      waited += const Duration(milliseconds: 250)
    ) {
      await tester.pump(const Duration(milliseconds: 250));
      now = _look();
    }
    if (now.content == before.content) return now;
    await settle();
    return _look();
  }

  static const _patience = Duration(milliseconds: 1500);

  /// Whether a press on a sheet, dialog or menu shows only a page that was
  /// there before: what the button opens may still be on its way, and how fast
  /// the computer is must not decide which pages a walk sees.
  bool _closedOnly(WalkPage page, WalkTarget target, _Screen after) {
    if (!page.base.contains('over:') || _closes.hasMatch(target.label)) {
      return false;
    }
    final to = _known(after, page);
    return to != null && !identical(to, page);
  }

  _Screen _look() {
    final targets = <WalkTarget>[];
    final selected = <String>[];
    final texts = <String>[];
    final headers = <String>[];
    final mute = <String>[];
    final content = StringBuffer();
    final view = tester.binding.renderViews.first;
    final ratio = view.flutterView.devicePixelRatio;
    final window = Offset.zero & (view.flutterView.physicalSize / ratio);

    readSemantics(tester, (node, data, label, rect, whole) {
      final flags = data.flagsCollection;
      content.writeln(
        '$label|${data.value}|${flags.isSelected}|${flags.isChecked}'
        '|${flags.isToggled}|${flags.isExpanded}|${whole.center}',
      );
      final field = flags.isTextField && !flags.isReadOnly;
      final can = {
        if (field) Press.type,
        // A button that lacks the action can still be tapped, only not with a
        // screen reader.
        if (!field && (data.hasAction(SemanticsAction.tap) || flags.isButton))
          Press.tap,
        if (!field && data.hasAction(SemanticsAction.longPress)) Press.long,
      };
      final visible = rect.width > 4 && rect.height > 4;
      if (label.isNotEmpty && can.isEmpty) texts.add(label);
      if (flags.isHeader && label.isNotEmpty) headers.add(label);
      if (flags.isSelected == Tristate.isTrue && label.isNotEmpty) {
        selected.add(label.replaceAll(_volatile, '#'));
      }
      if (can.isNotEmpty && visible && flags.isEnabled != Tristate.isFalse) {
        if (label.isEmpty) {
          mute.add('${field ? 'a field' : 'a button'} without a name');
        } else if (can.contains(Press.tap) &&
            !data.hasAction(SemanticsAction.tap)) {
          mute.add(
            '"${label.replaceAll(_volatile, '#')}" without a tap action',
          );
        }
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
    });

    for (final target in targets) {
      target.keepOff(targets.map((t) => t.rect));
    }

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
    final classLine = classesHere.join('>');
    unreadable.addAll([for (final what in mute) '$classLine: $what']);
    final title = headers.lastOrNull?.replaceAll(_volatile, '#');
    String kind(String selected) => [
      title != null && app.titleCounts(classLine)
          ? '$classLine>"$title"'
          : classLine,
      selected,
      if (overlay) 'over:${texts.firstOrNull?.replaceAll(_volatile, '#')}',
    ].join('|');
    return _Screen(
      targets,
      kind(selected.take(4).join(',')),
      kind(''),
      {
        for (final t in targets)
          // List rows and links in a note are content, not another page.
          if (!t.row && !app.isContent(t.label)) t.name,
      },
      content.toString(),
      page: classesHere.lastOrNull ?? '',
      overlay: overlay,
    );
  }

  /// The page on screen, or null for a new one. Two pages can look the same (a
  /// sheet with and without an unfolded row): then it is [expected].
  WalkPage? _known(_Screen screen, [WalkPage? expected]) {
    WalkPage? best;
    var score = 0.5;
    for (final page in [...pages, ?expected]) {
      if (page.base != screen.base &&
          !(identical(page, expected) && _over(page.base, screen.base))) {
        continue;
      }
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

  /// The same menu or dialog, whatever page lies behind it: that depends on
  /// what was opened before.
  static bool _over(String a, String b) {
    final [one, two] = [a.indexOf('|over:'), b.indexOf('|over:')];
    return one >= 0 && two >= 0 && a.substring(one) == b.substring(two);
  }

  /// True when [page] is on screen after its way was played back. From a
  /// [fresh] start the way decides: a page of the same kind that looks
  /// different by now (another day) is still this page.
  bool _arrived(WalkPage page, {required bool fresh}) {
    final screen = _look();
    if (identical(_known(screen, page), page)) return true;
    if (screen.base != page.base) {
      _lost = 'the way ended on ${screen.kind}';
      return false;
    }
    if (fresh) {
      page.views.add(screen.controls);
    } else {
      _lost = 'the way ended on another page like ${screen.kind}';
    }
    return fresh;
  }

  /// The way from the last main tab on it: that tab is on the first page too,
  /// so the presses before it are not needed.
  List<WalkStep> _fromTab(List<WalkStep> way) {
    if (starts.isNotEmpty) return way;
    final last = way.lastIndexWhere((step) => _mainTabs.contains(step.$1));
    return last <= 0 ? way : way.sublist(last);
  }

  /// Remembers another way to a page, and takes it when it is shorter.
  void _way(WalkPage page, List<WalkStep> path) {
    bool same(List<WalkStep> other) => '$other' == '$path';
    if (page.path.isEmpty || same(page.path) || page.others.any(same)) return;
    if (path.length < page.path.length) {
      page.others.insert(0, page.path);
      page.path = path;
    } else if (path.length <= page.path.length + 2) {
      page.others.add(path);
    }
    if (page.others.length > 3) page.others.removeLast();
  }

  Future<WalkPage> _pageOf(_Screen screen, List<WalkStep> path) async {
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
    if (onPage case final seen?) {
      await settle();
      await seen(page: screen.page, kind: page.kind, overlay: screen.overlay);
    }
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

  /// Leaves the page, so it comes after what else is on it.
  static final _closes = RegExp(
    r'^(back|cancel|close( sheet)?|dismiss( menu)?|scrim|done)$',
    caseSensitive: false,
  );

  /// The main places of the app, as Flutter names them for a screen reader.
  /// Pressed first, so that the ways to all other pages are short.
  static final _tabs = RegExp(r'\bTab \d+ of \d+$');

  /// What a press did, without the tab or title of the page it opened.
  static String _sort(String result) => result.split('|').first;

  /// A menu or dialog over a list has things to choose, not the list's rows.
  bool _listsContent(WalkPage page) =>
      !page.kind.contains('|over:') && app.listsContent(page.kind);

  List<String> _things(WalkPage page, WalkTarget t, Press how) =>
      _content['${_sort(page.kind)}|${t.shape}|${how.name}'] ??= [];

  /// The next press on this page: tabs, what stays or opens, then typing, which changes the page,
  /// then what deletes it.
  (WalkTarget, Press)? _next(WalkPage page, _Screen screen) {
    for (final t in screen.targets) {
      for (final how in t.can) {
        page.seen.putIfAbsent((t.key, how), () => t.label);
      }
    }
    int turn(String label) => _tabs.hasMatch(label)
        ? 0
        : _closes.hasMatch(label)
        ? 2
        : _ends.hasMatch(label)
        ? 3
        : 1;
    for (final (how, order) in [
      (Press.tap, 0),
      (Press.tap, 1),
      (Press.long, null),
      (Press.type, null),
      (Press.tap, 2),
      (Press.tap, 3),
    ]) {
      for (final t in screen.targets) {
        if (order != null && turn(t.label) != order) continue;
        final step = (t.key, how);
        if (!t.can.contains(how)) continue;
        final still = page.still[step];
        if (still != null && (still - t.rect.center.dy).abs() > 20) {
          page.still.remove(step);
          return (t, how);
        }
        if (page.done.containsKey(step)) continue;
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
        final own = isOwn(t.label, app.words);
        if (!own && _listsContent(page)) {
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
            !own &&
            (rows.length >= (how == Press.long ? rowsPerList : 30) ||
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
    log(jsonEncode({'event': 'visit', 'page': page.name}));
    if (!await _open(page)) {
      _leave(page);
      return;
    }
    page.lost = '';
    var screen = _look();
    _remember(page, screen, const []);
    var scrolls = 0;
    while (!_timeUp) {
      final next = _next(page, screen);
      if (next == null) {
        if (scrolls++ >= 25 || !await _scroll()) {
          if (await _bringBack(page)) {
            screen = _look();
            scrolls = 0;
            continue;
          }
          log(jsonEncode({'event': 'complete', 'page': page.name}));
          return;
        }
        screen = _look();
        _remember(page, screen, const []);
        if (screen.base == page.base && _known(screen, page) == null) {
          page.views.add(screen.controls);
        }
        continue;
      }
      final (target, how) = next;
      final step = (target.key, how);
      final again = page.done.containsKey(step);
      final result = await _press(page, target, how);
      page.done[step] = result;
      var after = _look();
      if (how == Press.tap &&
          !_results.containsKey((target.name, how)) &&
          (after.content == screen.content ||
              _closedOnly(page, target, after))) {
        after = await _late(after);
      }
      final to = _known(after, page);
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
      if (outcome == 'no change' && how == Press.tap && !again) {
        page.still[step] = target.rect.center.dy;
      }
      (_results[(target.name, how)] ??= []).add(outcome);
      if (_listsContent(page)) {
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
        final whole = [...page.path, ...?page.behind[target.key], step];
        final way = _fromTab(whole);
        if (to != null) {
          _way(to, way);
          await _pressAgain(page, target, how);
        } else {
          final fresh = await _pageOf(after, way);
          await _pressAgain(page, target, how);
          // For a page that did depend on what came before the tab.
          if (way.length < whole.length) fresh.others.add(whole);
          if (way.length <= _depth) {
            await _finish(fresh);
          } else {
            _queue.add(fresh);
          }
        }
        if (!await _onward(page)) {
          await _back();
          if (!await _open(page)) return _leave(page);
        }
        scrolls = 0;
      } else {
        _remember(page, after, [...?page.behind[target.key], step]);
      }
      screen = _look();
    }
  }

  /// A button that opened something is left with Back and pressed once more:
  /// what the first visit leaves behind can keep it from ever opening again.
  /// Afterwards the page it opens is on screen again, as after the first press.
  Future<void> _pressAgain(WalkPage page, WalkTarget target, Press how) async {
    if (how != Press.tap ||
        _tabs.hasMatch(target.label) ||
        _closes.hasMatch(target.label) ||
        _ends.hasMatch(target.label) ||
        app.isContent(target.label)) {
      return;
    }
    final content = target.row && !isOwn(target.label, app.words);
    if (!_twice.add(
      content ? '${page.base}|${target.shape}' : '${page.base}|${target.name}',
    )) {
      return;
    }
    await _back();
    final before = _look();
    // Back can ask something, or close more than was opened.
    if (!app.healthy || !identical(_known(before, page), page)) return;
    final same = before.targets.where((t) => t.key == target.key).firstOrNull;
    if (same == null || !same.can.contains(how)) return;
    await _press(null, same, how);
    var after = _look();
    if (after.content == before.content) {
      after = await _late(after, const Duration(seconds: 5));
    }
    if (after.content != before.content || app.takeOutside().isNotEmpty) return;
    final text =
        '${page.kind}: ${target.label}: opened something the first time; after '
        'Back a second press did nothing';
    _dead.add(text);
    log(jsonEncode({'event': 'dead', 'text': text}));
  }

  /// Notes for the buttons that are new on this page which presses brought them
  /// up; none for those that were there from the start.
  void _remember(WalkPage page, _Screen screen, List<WalkStep> presses) {
    for (final target in screen.targets) {
      _places['${page.base}\t${target.key}'] = target.rect;
      if (page.keys.add(target.key) &&
          presses.isNotEmpty &&
          presses.length <= 4) {
        page.behind[target.key] = presses;
      }
    }
  }

  /// Repeats the presses that brought up a button which was seen, not pressed
  /// and is gone: first on the page as it is, then after a fresh start. One
  /// that was there from the start is looked for once more from the top. False
  /// when nothing is left to try.
  Future<bool> _bringBack(WalkPage page) async {
    for (final step in page.seen.keys.toList()) {
      if (page.done.containsKey(step)) continue;
      final presses = page.behind[step.$1];
      // Looking through a long list for each of many buttons writes nothing
      // for a minute, which would be taken for a hanging app.
      log(jsonEncode({'event': 'again', 'page': page.name, 'key': step.$1}));
      if (presses == null) {
        if (page.tried.putIfAbsent(step.$1, () => 0) > 0) continue;
        page.tried[step.$1] = 1;
        if (!await _open(page)) return false;
        await _toTop();
        if (await _find(step.$1) != null) return true;
        continue;
      }
      final times = page.tried.update(
        '$presses',
        (n) => n + 1,
        ifAbsent: () => 1,
      );
      if (times > 2) continue;
      if (times == 2) await _restart();
      if (await _open(page) && await _play(presses)) return true;
    }
    // Where the page stands when there is nothing more to bring back.
    return false;
  }

  /// A page that could not be opened again is tried once more at the end.
  void _leave(WalkPage page) {
    page.lost = _lost;
    log(jsonEncode({'event': 'unreached', 'page': page.name, 'why': _lost}));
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
    await _uncover(target);
    var result = '';
    switch (how) {
      case Press.tap:
        await tester.tapAt(target.point);
      case Press.long:
        await tester.longPressAt(target.point);
      case Press.type:
        result = await _type(target, check: page != null);
    }
    await settle();
    return result;
  }

  /// By its name: Material comes from another package in each app.
  static final _messages = find.byElementPredicate(
    (element) => '${element.widget.runtimeType}' == 'SnackBar',
  );

  /// Waits until no message lies over [target]. It goes by itself after four
  /// seconds, but messages wait in line. A message's own button is pressed.
  Future<void> _uncover(WalkTarget target) async {
    bool covered() => _messages.evaluate().any((bar) {
      final box = bar.renderObject! as RenderBox;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (!rect.contains(target.point)) return false;
      final own = find.descendant(
        of: find.byElementPredicate((e) => identical(e, bar)),
        matching: find.byType(Text),
      );
      return !own.evaluate().any((e) {
        final text = (e.widget as Text).data ?? '';
        return text.isNotEmpty && target.label.contains(text);
      });
    });
    for (var i = 0; i < 24 && covered(); i++) {
      await tester.pump(const Duration(milliseconds: 500));
      await settle();
    }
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
    await tester.tapAt(target.point);
    await settle();
    var field = _focused();
    if (field == null) {
      // An open list of suggestions lay over it, and the tap closed that; or
      // the phone's keyboard moved it between looking and tapping.
      await tester.pump(const Duration(milliseconds: 500));
      await settle();
      final again = _look().targets
          .where((t) => t.field && t.key == target.key)
          .firstOrNull;
      if (again == null) return 'the field was gone before typing';
      await tester.tapAt(again.point);
      await settle();
      field = _focused();
    }
    if (field == null) return 'PROBLEM: no focus after two taps';
    final old = field.widget.controller.text;
    final number =
        field.widget.keyboardType.index == TextInputType.number.index;
    var text = number ? '${7 + _texts++ % 90}' : 'Tea with Lena ${++_texts}';
    Future<void> enter(String whole) async {
      field!.updateEditingValue(
        TextEditingValue(
          text: whole,
          selection: TextSelection.collapsed(offset: whole.length),
        ),
      );
      await settle();
    }

    await enter(old.isEmpty || number ? text : '$old $text');
    if (field.mounted &&
        (field.widget.inputFormatters?.isNotEmpty ?? false) &&
        !field.widget.controller.text.contains(text)) {
      // The field takes only some characters: a number, a colour, a code.
      text = '12';
      await enter(text);
    }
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
              // The text can be shorter: "12" in a field for numbers.
              extentOffset: start + min(3, text.length),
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
    // What the phone's Back does.
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    await tester.binding.handlePopRoute();
    await settle();
    app.takeOutside();
  }

  /// Opens [page] from a page on the way to it, when one is on screen.
  Future<bool> _onward(WalkPage page) async {
    final here = _known(_look(), page);
    if (here == null) return false;
    if (identical(here, page)) return true;
    final done = here.path.length;
    if (done >= page.path.length) return false;
    for (var i = 0; i < done; i++) {
      if (here.path[i] != page.path[i]) return false;
    }
    return await _play(page.path.sublist(done)) && _arrived(page, fresh: false);
  }

  /// Opens [page] by playing back its presses: first from the first page,
  /// then on a fresh start, then on the other ways that led to it.
  Future<bool> _open(WalkPage page) async {
    if (app.healthy && await _onward(page)) return true;
    final from = _clock.elapsedMilliseconds;
    final why = <String>[];
    var fresh = false;
    var tries = 0;
    void note({required bool opened}) => log(
      jsonEncode({
        'event': 'open',
        'page': page.name,
        'opened': opened,
        'tries': tries,
        'fresh': fresh,
        'lost': why,
        'ms': _clock.elapsedMilliseconds - from,
      }),
    );
    for (final path in [page.path, page.path, ...page.others]) {
      replays++;
      tries++;
      fresh = fresh || !app.healthy || !await app.home(tester);
      if (fresh) await _restart();
      await settle();
      if (await _play(path) && _arrived(page, fresh: fresh)) {
        if (why.isNotEmpty && !identical(path, page.path)) {
          page.others
            ..remove(path)
            ..add(page.path);
          page.path = path;
        }
        note(opened: true);
        return true;
      }
      if (!why.contains(_lost)) why.add(_lost);
      fresh = true;
    }
    _lost = why.join('; ');
    note(opened: false);
    return false;
  }

  static const _door = 'door|';

  Future<bool> _play(List<WalkStep> path) async {
    for (final (key, how) in path) {
      if (key.startsWith(_door)) {
        _where = key;
        final way = app.doors[key.substring(_door.length)];
        if (way == null) {
          _lost = 'no way in named "${key.substring(_door.length)}"';
          return false;
        }
        try {
          await way();
        } catch (error, stack) {
          _error(error, stack, 'the way in');
          _lost = 'the way in broke: $error'.split('\n').first;
          return false;
        }
        await settle();
        continue;
      }
      var target = await _find(key);
      if (target == null) {
        // The page of the press before may open late.
        final before = _look();
        if ((await _late(before)).content != before.content) {
          target = await _find(key);
        }
      }
      if (target == null) {
        _lost = 'no "$key" on ${_look().kind}';
        return false;
      }
      await _press(null, target, how);
      app.takeOutside();
    }
    return true;
  }

  /// The button of a way, scrolled to when needed. When it is gone, one that
  /// moved sideways, or the only one that begins the same (a row that says
  /// "Overdue" or "synced" since), or the one in its place (a menu's button
  /// that shows the last choice).
  Future<WalkTarget?> _find(String key) async {
    final name = key.substring(0, key.lastIndexOf('|'));
    for (final exact in const [true, false]) {
      if (!exact) await _toTop();
      for (var i = 0; i < 25; i++) {
        final targets = _look().targets;
        var found = targets.where((t) => t.key == key).toList();
        if (!exact) {
          found = targets.where((t) => t.name == name).toList();
          if (found.isEmpty && name.length > 24) {
            final start = name.substring(0, 24);
            found = targets.where((t) => t.name.startsWith(start)).toList();
            if (found.length > 1) found = const [];
          }
        }
        if (found.isNotEmpty) return found.first;
        if (!await _scroll()) break;
      }
    }
    await _toTop();
    final screen = _look();
    final place = _places['${screen.base}\t$key'];
    if (place == null) return null;
    return screen.targets
        .where(
          (t) =>
              t.field == key.startsWith('field') &&
              (t.rect.centerLeft - place.centerLeft).distance < 12 &&
              (t.rect.height - place.height).abs() < 12,
        )
        .firstOrNull;
  }

  /// A calendar that turns month by month through a hundred years: looking
  /// for a button there took minutes and passed for an app that hung.
  bool _endless(ScrollPosition position) =>
      position is PageMetrics &&
      position.maxScrollExtent - position.minScrollExtent >
          100 * position.viewportDimension;

  Future<void> _toTop() async {
    for (final element in find.byType(Scrollable).hitTestable().evaluate()) {
      if (element.findAncestorWidgetOfExactType<EditableText>() != null) {
        continue;
      }
      final position =
          ((element as StatefulElement).state as ScrollableState).position;
      if (position.hasContentDimensions &&
          position.hasPixels &&
          !_endless(position)) {
        position.jumpTo(position.minScrollExtent);
      }
    }
    await settle();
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
      if (_endless(position)) continue;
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

  /// Why a button that was seen was never pressed.
  String _why(WalkPage page, WalkStep step) {
    if (page.lost.isNotEmpty) {
      return 'the page did not open again: ${page.lost}';
    }
    if (page.visits == 0) return 'the page was not opened again';
    if (page.behind[step.$1] case final way?) {
      final presses = [
        for (final (key, how) in way) '${key.split('|')[1]} (${how.name})',
      ];
      return 'comes up after ${presses.join(', ')}, and did not again';
    }
    return 'was gone from the page when it was its turn';
  }

  Map<String, Object?> _report(Object? failure) {
    bool pressed(String result) =>
        !const {'same as elsewhere', 'row like the others'}.contains(result);
    final all = <String>{};
    final hit = <String>{};
    final problems = <String>[];
    final missing = <String, String>{};
    final alike = <String, String>{};
    for (final page in pages) {
      for (final MapEntry(key: step, value: label) in page.seen.entries) {
        final name =
            '${step.$1.substring(0, step.$1.lastIndexOf('|'))}'
            '|${step.$2.name}';
        all.add(name);
        final result = page.done[step];
        if (result == null) {
          missing[id(page.base, step)] =
              '${page.kind}: $label (${step.$2.name}): ${_why(page, step)}';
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
      'broken': failure != null,
      'finished': failure == null && !_timeUp && _queue.isEmpty,
      'seconds': _clock.elapsed.inSeconds,
      'presses': presses,
      'replays': replays,
      'restarts': restarts,
      'pages': pages.length,
      'buttons': all.length,
      'pressed': hit.length,
      // By name, so that the parts of a run that was started again add up.
      'seenNames': all.toList(),
      'pressedNames': hit.toList(),
      'pageClasses': classes.toList()..sort(),
      'unreadable': unreadable.toList(),
      'unreached': [
        for (final page in pages)
          if (page.visits > 0 && page.done.isEmpty) '${page.name} ${page.kind}',
      ],
      // By the id of the press: another start may have done it.
      'missing': missing,
      // Never pressed anywhere, only something that looks the same.
      'alike': {
        for (final MapEntry(key: name, value: text) in alike.entries)
          if (!hit.contains(name)) name: text,
      },
      'checks': checks,
      'problems': [
        for (final MapEntry(key: what, value: wrong) in checks.entries)
          if (wrong != null) 'CHECK $what: $wrong',
        ...problems,
        ..._dead,
      ],
      'errors': errors,
    };
  }
}
