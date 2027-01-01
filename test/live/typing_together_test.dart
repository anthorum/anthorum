import 'dart:math';

import 'package:anthorum/live/late_keys.dart';
import 'package:anthorum/live/live_text.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/widgets/virtual_plain_editor.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' hide LiveText;
import 'package:flutter_test/flutter_test.dart';

/// One person at one device: the keyboard of the system, which has its own
/// copy of the text, the editor, and the text the devices share. A message
/// between the keyboard and the editor takes up to [lag] steps each way.
class _Person {
  _Person(String source, this.words, this.lag, int seed)
    : live = LiveText(source),
      random = Random(seed) {
    editor = AnthorumEditingController(
      source: source,
      onSourceChanged: (text) {
        final update = live.replace(text);
        if (update != null) out.add(update);
      },
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    keyboard = known = editor.value;
    keys = LateKeys.of(editor);
    editor.addListener(_push);
  }

  late final AnthorumEditingController editor;
  late final LateKeys keys;
  final LiveText live;
  final String words;
  final int lag;
  final Random random;
  final out = <Uint8List>[];
  final toKeyboard = <(int, TextEditingValue)>[];
  final toEditor = <(int, TextEditingValue)>[];
  late TextEditingValue keyboard;
  late TextEditingValue known;
  var now = 0;
  var typed = 0;
  var receiving = false;

  void caretBehind(String text) {
    editor.selection = TextSelection.collapsed(
      offset: editor.text.indexOf(text) + text.length,
    );
    keyboard = known;
    toKeyboard.clear();
  }

  /// As the text field does: only what the keyboard does not know yet.
  void _push() {
    if (receiving || editor.value == known) return;
    known = editor.value;
    toKeyboard.add((now + random.nextInt(lag + 1), known));
  }

  void key() {
    if (typed == words.length) return;
    final at = keyboard.selection.extentOffset;
    keyboard = TextEditingValue(
      text: keyboard.text.replaceRange(at, at, words[typed++]),
      selection: TextSelection.collapsed(offset: at + 1),
    );
    toEditor.add((now + random.nextInt(lag + 1), keyboard));
  }

  void step() {
    now++;
    while (toKeyboard.isNotEmpty && toKeyboard.first.$1 <= now) {
      keyboard = toKeyboard.removeAt(0).$2;
    }
    while (toEditor.isNotEmpty && toEditor.first.$1 <= now) {
      final value = toEditor.removeAt(0).$2;
      receiving = true;
      known = value;
      editor.value = value.text == editor.text
          ? value
          : keys.formatEditUpdate(editor.value, value);
      receiving = false;
      _push();
    }
  }

  void take(Uint8List update) {
    final change = live.apply(update);
    if (change != null) editor.takeSource(change.text);
  }

  bool get idle =>
      typed == words.length && toKeyboard.isEmpty && toEditor.isEmpty;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const mine = ' for walking in the mountains';
  const theirs = ' from the shop with two friends';

  String run(int lag, int seed, String source, String one, String two) {
    final a = _Person(source, mine, lag, seed)..caretBehind(one);
    final b = _Person(source, theirs, lag, seed + 1)..caretBehind(two);
    final random = Random(seed);
    for (var i = 0; i < 4000; i++) {
      if (random.nextInt(3) == 0) a.key();
      if (random.nextInt(3) == 0) b.key();
      a.step();
      b.step();
      if (random.nextInt(2) == 0) {
        for (final update in [...a.out]) {
          b.take(update);
        }
        a.out.clear();
      }
      if (random.nextInt(2) == 0) {
        for (final update in [...b.out]) {
          a.take(update);
        }
        b.out.clear();
      }
      if (a.idle && b.idle && a.out.isEmpty && b.out.isEmpty) break;
    }
    expect(a.live.text, b.live.text);
    expect(a.editor.text, b.editor.text);
    a.editor.dispose();
    b.editor.dispose();
    return a.live.text;
  }

  for (final lag in [0, 3]) {
    test('both type in one list, the keyboard $lag steps behind', () {
      for (var seed = 0; seed < 40; seed++) {
        expect(
          run(lag, seed, '- boots\n- torch', 'boots', 'torch'),
          '- boots$mine\n- torch$theirs',
          reason: 'seed $seed',
        );
      }
    });

    test('both type in one line, the keyboard $lag steps behind', () {
      for (var seed = 0; seed < 40; seed++) {
        expect(
          run(lag, seed, 'We take boots and a torch.', 'boots', 'torch'),
          'We take boots$mine and a torch$theirs.',
          reason: 'seed $seed',
        );
      }
    });
  }

  test('a word the keyboard ends late takes no letter of the other away', () {
    for (final now in ['boots ab', 'boots! a']) {
      final field = TextEditingController();
      addTearDown(field.dispose);
      final keys = LateKeys.of(field);
      field.value = const TextEditingValue(
        text: 'boots a',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 0, end: 5),
      );
      // One letter of the other person: elsewhere, or right at the caret.
      keys.othersTyped();
      field.value = movedValue(field.value, now);
      // The same text with the same caret, only no longer composed.
      final value = keys.formatEditUpdate(
        field.value,
        const TextEditingValue(
          text: 'boots a',
          selection: TextSelection.collapsed(offset: 5),
        ),
      );
      expect(value.text, now);
      expect(value.selection, field.selection);
      expect(value.composing, TextRange.empty);
    }
  });

  test('steady typing of another person keeps only the texts of the last '
      'seconds', () {
    final field = TextEditingController(text: 'boots');
    addTearDown(field.dispose);
    var now = DateTime(2027);
    final keys = LateKeys(field, now: () => now);
    for (var i = 0; i < 100; i++) {
      now = now.add(const Duration(milliseconds: 500));
      keys.othersTyped();
      field.text = 'a${field.text}';
    }
    expect(keys.heldTexts, lessThan(8));
    // The text before the last one was here until just now: a key on it counts.
    final before = field.text;
    now = now.add(const Duration(milliseconds: 1900));
    keys.othersTyped();
    field.text = 'a$before';
    final value = keys.formatEditUpdate(
      field.value,
      TextEditingValue(
        text: '$before!',
        selection: TextSelection.collapsed(offset: before.length + 1),
      ),
    );
    expect(value.text, 'a$before!');
  });

  // A key pressed on 'boots' arrives after the other person's 'a torch and '.
  const late = TextEditingValue(
    text: 'boots!',
    selection: TextSelection.collapsed(offset: 6),
  );

  testWidgets('the page takes a late key and keeps the other text', (
    tester,
  ) async {
    final controller = AnthorumEditingController(
      source: 'boots',
      onSourceChanged: (_) {},
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: controller,
            onInsert: () async {},
          ),
        ),
      ),
    );
    await tester.showKeyboard(find.byType(TextField));
    controller.selection = const TextSelection.collapsed(offset: 5);
    controller.takeSource('a torch and boots');
    tester.testTextInput.updateEditingValue(late);
    await tester.pump();
    expect(controller.text, 'a torch and boots!');
  });

  testWidgets('a long page takes a late key and keeps the other text', (
    tester,
  ) async {
    final key = GlobalKey<VirtualPlainEditorState>();
    var source = 'boots';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VirtualPlainEditor(
            key: key,
            source: source,
            onChanged: (value) => source = value,
          ),
        ),
      ),
    );
    await tester.showKeyboard(find.byType(TextField));
    key.currentState!.takeSource('a torch and boots');
    tester.testTextInput.updateEditingValue(late);
    await tester.pump();
    key.currentState!.flush();
    expect(source, 'a torch and boots!');
    await tester.pump(const Duration(seconds: 1));
  });
}
