// The half of the newcomer role that runs inside the app: it writes down what
// a person sees, does the one move that comes back, and counts.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show CheckedState, Tristate;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'newcomer.dart';
import 'shots.dart';
import 'walk.dart';

/// What the desk needs to know about the app.
abstract class NewcomerApp {
  /// Starts the app on fresh made-up data, on the screen where [job] begins.
  Future<void> start(WidgetTester tester, String job);

  /// The phone's own buttons.
  Future<void> back();
  Future<void> home();

  /// Whether the goal is reached, from the app's data or [seen], the words on
  /// the screen: what the player says does not count.
  Future<bool> reached(String job, Iterable<String> seen);

  /// How far a goal was reached that a test can't finish, or null.
  String? get way => null;
}

class _Thing {
  _Thing(
    this.words,
    this.rect,
    this.at, {
    this.field = false,
    this.on = false,
    this.grey = false,
    this.name = '',
    this.pressed = false,
  });
  final String words;

  /// What a screen reader says for it.
  final String name;

  /// Something to press, not loose words.
  final bool pressed;
  final Rect rect;
  final Offset at;
  final bool field, on, grey;
}

/// Plays the job named in config.json of [box] and writes outcome.json. The
/// moves come from outside: `dart run button_walk newcomer`.
Future<Map<String, Object?>> newcomerIn(
  Directory box,
  WidgetTester tester,
  NewcomerApp app,
) async {
  final config =
      jsonDecode(File('${box.path}/config.json').readAsStringSync()) as Map;
  final job = config['newcomer'] as String;
  final most = config['steps'] as int;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  final semantics = tester.ensureSemantics();
  final banner = WidgetsApp.debugAllowBannerOverride;
  WidgetsApp.debugAllowBannerOverride = false;
  final shots = Shots(tester, box, pixels: 1);
  final clock = Stopwatch();
  final seenBefore = <String>{};
  final errors = <String>[];
  final before = FlutterError.onError;
  FlutterError.onError = (details) =>
      errors.add('${details.exception}'.split('\n').first);
  var taps = 0, turnedBack = 0, nothing = 0;
  int? reachedAt;
  String end = 'out of steps', say = '', note = '', look = '';
  var last = <_Thing>[];
  try {
    await shots.loadFonts();
    await app.start(tester, job);
    clock.start();
    for (var step = 1; step <= most; step++) {
      last = await _quietLook(tester, shots);
      final now = [
        for (final t in last) '${t.words}|${t.on}|${t.grey}|${t.rect.center}',
      ].join('\n');
      if (step > 1) {
        if (now == look) {
          nothing++;
          note = 'nothing changed';
        } else if (seenBefore.contains(now)) {
          turnedBack++;
        }
      }
      look = now;
      seenBefore.add(now);
      if (reachedAt == null &&
          await app.reached(job, last.map((t) => t.words))) {
        reachedAt = step;
      }
      await shots.picture(stepPicture(step));
      final size = tester.view.physicalSize / tester.view.devicePixelRatio;
      writeWhole(stepFile(box, step), {
        if (note.isNotEmpty) 'note': note,
        'things': [
          for (final t in last)
            {
              'words': t.words,
              'x': (t.rect.center.dx / size.width * 100).round(),
              'y': (t.rect.center.dy / size.height * 100).round(),
              if (t.field) 'field': true,
              if (t.on) 'on': true,
              if (t.grey) 'grey': true,
              if (t.name.isNotEmpty) 'name': t.name,
              if (t.pressed) 'size': t.rect.shortestSide.round(),
            },
        ],
      });
      note = '';
      final move = await _nextMove(tester, moveFile(box, step));
      final how = move['do'] as String;
      if (how == 'done' || how == 'giveup') {
        end = how == 'done' ? 'done' : 'gave up';
        say = move['say'] as String? ?? '';
        break;
      }
      final thing = move['n'] == null ? null : last[(move['n'] as int) - 1];
      if (how != 'scroll') taps++;
      try {
        await _do(tester, app, how, thing, move);
      } catch (error) {
        errors.add('$error'.split('\n').first);
      }
    }
    clock.stop();
    last = await _quietLook(tester, shots);
    final finished = await app.reached(job, [for (final t in last) t.words]);
    final outcome = {
      'job': job,
      'finished': finished || reachedAt != null && end == 'done',
      'reachedAt': reachedAt,
      'end': end,
      'way': app.way,
      'say': say,
      'taps': taps,
      'turnedBack': turnedBack,
      'nothing': nothing,
      'screens': seenBefore.length,
      'seconds': clock.elapsed.inSeconds,
      'lastScreen': [
        for (final t in last)
          if (t.words.isNotEmpty) t.words,
      ].take(4).join(' / '),
      'errors': errors.toSet().toList(),
    };
    writeWhole(File('${box.path}/outcome.json'), outcome);
    return outcome;
  } finally {
    FlutterError.onError = before;
    WidgetsApp.debugAllowBannerOverride = banner;
    semantics.dispose();
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
  }
}

/// Looks until two looks are the same: a person waits for a page to open.
Future<List<_Thing>> _quietLook(WidgetTester tester, Shots shots) async {
  var before = '';
  for (var i = 0; ; i++) {
    await settleFrames(tester);
    final things = _look(tester, shots);
    final now = [for (final t in things) '${t.words}${t.rect}'].join('\n');
    if (now == before || i == 12) return things;
    before = now;
    await tester.pump(const Duration(milliseconds: 350));
  }
}

List<_Thing> _look(WidgetTester tester, Shots shots) {
  final size = tester.view.physicalSize / tester.view.devicePixelRatio;
  final targets = <(WalkTarget, bool, bool)>[];
  readSemantics(tester, (node, data, label, rect, _) {
    final flags = data.flagsCollection;
    final field = flags.isTextField && !flags.isReadOnly;
    final tap =
        data.hasAction(SemanticsAction.tap) ||
        data.hasAction(SemanticsAction.longPress) ||
        flags.isButton;
    if (!field && !tap || rect.width < 5 || rect.height < 5) return;
    // The barrier behind a sheet: an empty place, not a thing.
    if (!field &&
        rect.width > size.width * 0.9 &&
        rect.height > size.height * 0.9) {
      return;
    }
    targets.add((
      WalkTarget(label, rect, {field ? Press.type : Press.tap}, row: false),
      flags.isSelected == Tristate.isTrue ||
          flags.isChecked == CheckedState.isTrue ||
          flags.isToggled == Tristate.isTrue,
      flags.isEnabled == Tristate.isFalse,
    ));
  });
  final words = shots.words();
  double area(Rect r) => r.width * r.height;
  // Words belong to the smallest thing around them.
  final own = <int, List<(String, Rect)>>{};
  final free = <(String, Rect)>[];
  for (final word in words) {
    int? best;
    for (final (i, (target, _, _)) in targets.indexed) {
      if (!target.rect.inflate(2).contains(word.$2.center)) continue;
      if (best == null || area(target.rect) < area(targets[best].$1.rect)) {
        best = i;
      }
    }
    best == null ? free.add(word) : (own[best] ??= []).add(word);
  }
  final things = <_Thing>[
    for (final (words, rect) in free) _Thing(words, rect, rect.center),
  ];
  for (final (i, (target, on, grey)) in targets.indexed) {
    target.keepOff(targets.map((t) => t.$1.rect));
    final said = own[i] ?? const [];
    final text = said.map((w) => w.$1).toSet().join(' · ');
    if (const {
      'scrim',
      'dismiss',
      'dismiss menu',
      'close sheet',
    }.contains(target.label.toLowerCase())) {
      things.add(_Thing('(the dimmed page behind)', target.rect, target.point));
      continue;
    }
    // A box around other things, without words of its own, is not a thing.
    if (text.isEmpty &&
        targets.any(
          (t) => t.$1 != target && target.rect.contains(t.$1.rect.center),
        )) {
      continue;
    }
    things.add(
      _Thing(
        text.length > 300 ? '${text.substring(0, 300)}…' : text,
        target.rect,
        target.point,
        field: target.field,
        on: on,
        grey: grey,
        name: target.label,
        pressed: true,
      ),
    );
  }
  return things..sort((a, b) {
    final down = (a.rect.top / 12).round().compareTo((b.rect.top / 12).round());
    return down != 0 ? down : a.rect.left.compareTo(b.rect.left);
  });
}

Future<Map<String, Object?>> _nextMove(WidgetTester tester, File file) async {
  // The app stands still while the player thinks.
  while (!file.existsSync()) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
}

Future<void> _do(
  WidgetTester tester,
  NewcomerApp app,
  String how,
  _Thing? thing,
  Map<String, Object?> move,
) async {
  switch (how) {
    case 'tap':
      await tester.tapAt(thing!.at);
    case 'hold':
      await tester.longPressAt(thing!.at);
    case 'type':
      await tester.tapAt(thing!.at);
      await settleFrames(tester);
      final focus = FocusManager.instance.primaryFocus?.context;
      final field = focus?.findAncestorStateOfType<EditableTextState>();
      if (field == null) return; // nothing to type into: nothing changes
      final value = field.textEditingValue;
      final at = value.selection.isValid
          ? value.selection.end
          : value.text.length;
      final text = move['text']! as String;
      field.userUpdateTextEditingValue(
        TextEditingValue(
          text: value.text.replaceRange(at, at, text),
          selection: TextSelection.collapsed(offset: at + text.length),
        ),
        SelectionChangedCause.keyboard,
      );
    case 'scroll':
      final size = tester.view.physicalSize / tester.view.devicePixelRatio;
      final from = thing?.at ?? Offset(size.width / 2, size.height * 0.55);
      final far = Offset(size.width * 0.6, size.height * 0.4);
      await tester.timedDragFrom(from, switch (move['way']) {
        'down' => Offset(0, -far.dy),
        'up' => Offset(0, far.dy),
        'left' => Offset(-far.dx, 0),
        _ => Offset(far.dx, 0),
      }, const Duration(milliseconds: 300));
    case 'back':
      await app.back();
    case 'home':
      await app.home();
  }
  await settleFrames(tester);
}
