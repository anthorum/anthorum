// One job of a newcomer: taps by visible words only, a limit on them, every
// word on the way read, and no press that does nothing.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'newcomer_app.dart';

/// Words of ours that a newcomer should not meet. "vault" is only counted: the
/// owner keeps that word.
final _ourWords = {
  'extension': RegExp(r'\bextensions?\b', caseSensitive: false),
  'kind': RegExp(r'\bkinds?\b', caseSensitive: false),
  'pairing': RegExp(r'\bpairing\b', caseSensitive: false),
  'sync file': RegExp(r'\bsync files?\b', caseSensitive: false),
  '.typ': RegExp(r'\.typ\b', caseSensitive: false),
  '.anthorumsync': RegExp(r'\.anthorumsync\b', caseSensitive: false),
  'entity': RegExp(r'\bentit(y|ies)\b', caseSensitive: false),
};
final _vault = RegExp(r'\bvaults?\b', caseSensitive: false);

class Job {
  Job(this.tester, this.app, this.limit);

  final WidgetTester tester;
  final PhoneApp app;

  /// The most taps a person should need.
  final int limit;
  int taps = 0;

  /// What went wrong on the way, one plain line each.
  final problems = <String>{};

  /// The texts with "vault" in them that were shown on the way.
  final vaultSaid = <String>{};

  /// Every text on the screen now.
  List<String> words() => [
    for (final element in find.byType(RichText).evaluate())
      (element.widget as RichText).text
          .toPlainText(includeSemanticsLabels: false)
          .trim(),
    for (final element in find.byType(EditableText).evaluate())
      (element.widget as EditableText).controller.text.trim(),
  ].where((text) => text.isNotEmpty).toList();

  bool sees(String text) => words().any((shown) => shown.contains(text));

  void _read(Iterable<String> shown) {
    for (final text in shown) {
      for (final MapEntry(key: word, value: pattern) in _ourWords.entries) {
        if (pattern.hasMatch(text)) problems.add('says "$word"');
      }
      if (_vault.hasMatch(text)) vaultSaid.add(text);
    }
  }

  String _look() => [
    app.phone.place.name,
    app.phone.sheet ?? '',
    ...words(),
    for (final element in find.byType(Checkbox).evaluate())
      '${(element.widget as Checkbox).value}',
    'boxes ticked: ${find.byIcon(Icons.check_box).evaluate().length}',
    for (final element in find.byType(Switch).evaluate())
      '${(element.widget as Switch).value}',
    for (final element in find.byType(NavigationBar).evaluate())
      '${(element.widget as NavigationBar).selectedIndex}',
    for (final element in find.byType(ChoiceChip).evaluate())
      '${(element.widget as ChoiceChip).selected}',
  ].join('\n');

  Future<void> _frame() => tester.pump(const Duration(milliseconds: 50));

  /// Waits until [done], and says whether it came.
  Future<bool> until(
    bool Function() done, [
    Duration limit = const Duration(seconds: 20),
  ]) async {
    final clock = Stopwatch()..start();
    while (!done()) {
      if (clock.elapsed > limit) return false;
      await _frame();
    }
    return true;
  }

  /// Waits for the screen to stop changing, and reads it.
  Future<void> settle() async {
    var before = '';
    var same = 0;
    final clock = Stopwatch()..start();
    while (same < 3 && clock.elapsed < const Duration(seconds: 6)) {
      await _frame();
      final now = _look();
      same = now == before ? same + 1 : 0;
      before = now;
    }
    _read(words());
  }

  /// Waits until [text] is on the screen, which the job can't go on without.
  Future<void> expectWords(String text) async {
    if (!await until(() => sees(text))) _lost('"$text" does not show');
    await settle();
  }

  Never _lost(String why) => throw TestFailure(
    '$why after $taps taps. On the screen:\n  ${words().join('\n  ')}',
  );

  Finder _named(Pattern name) {
    final texts = name is String
        ? find.text(name, findRichText: true)
        : find.textContaining(name, findRichText: true);
    if (texts.hitTestable().evaluate().isNotEmpty) return texts.hitTestable();
    // The grey words of an empty field: a tap on them lands in the field.
    final field = find.widgetWithText(
      TextField,
      name is String ? name : '\x00',
    );
    if (field.hitTestable().evaluate().isNotEmpty) return field.hitTestable();
    return find.byTooltip(name).hitTestable();
  }

  bool offers(Pattern name) => _named(name).evaluate().isNotEmpty;

  /// Taps the words [name], or the icon whose tooltip they are.
  Future<void> tap(Pattern name, {bool first = false}) async {
    if (name == 'Settings') problems.add('needs Settings');
    if (!await until(() => offers(name))) _lost('no "$name" to tap');
    final found = _named(name);
    await _press('"$name"', () => tester.tap(first ? found.first : found.last));
  }

  Future<void> _press(String what, Future<void> Function() press) async {
    final before = _look();
    await press();
    taps++;
    await _frame();
    if (!await until(() => _look() != before, const Duration(seconds: 3))) {
      problems.add('nothing happens: $what');
    }
    await settle();
  }

  /// Presses and holds the words [name], for what can be done with them.
  Future<void> hold(String name) async {
    if (!await until(() => offers(name))) _lost('no "$name" to hold');
    await settle();
    await _press('holding "$name"', () => tester.longPress(_named(name).last));
  }

  /// Ticks the empty box beside the words [text]: a picture, so it needs the
  /// words that a long press shows.
  Future<void> tick(String text) async {
    final row = find.text(text, findRichText: true).hitTestable();
    if (row.evaluate().isEmpty) _lost('no "$text" to tick');
    final y = tester.getCenter(row.last).dy;
    final boxes = find.byIcon(Icons.check_box_outline_blank).hitTestable();
    for (var i = 0; i < boxes.evaluate().length; i++) {
      final box = boxes.at(i);
      if ((tester.getCenter(box).dy - y).abs() > 40) continue;
      final named = find.ancestor(
        of: box,
        matching: find.byWidgetPredicate(
          (w) => w is Tooltip && (w.message ?? '').isNotEmpty,
        ),
      );
      if (named.evaluate().isEmpty) problems.add('a box without a name');
      await _press('the box of "$text"', () => tester.tap(box));
      return;
    }
    _lost('no box beside "$text"');
  }

  /// Types into the field that has the cursor.
  Future<void> type(String text) async {
    final field = find.byWidgetPredicate(
      (w) => w is EditableText && w.focusNode.hasFocus,
    );
    if (!await until(() => field.evaluate().isNotEmpty)) {
      _lost('nowhere to type "$text"');
    }
    await tester.enterText(field.first, text);
    await settle();
  }

  Future<void> back() async {
    await _press('back', app.back);
  }

  /// Fails on anything that was met on the way; [known] is what still fails
  /// today, and it has to go from the list once it is repaired.
  void done(Set<String> known) {
    if (taps > limit) problems.add('takes $taps taps, more than $limit');
    expect(
      problems.difference(known),
      isEmpty,
      reason: 'new on this job (on the screen now: ${words().join(' | ')})',
    );
    expect(
      known.difference(problems),
      isEmpty,
      reason: 'repaired: take it off the list of this job',
    );
  }
}
