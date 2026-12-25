import 'dart:math';
import 'dart:typed_data';

import 'package:anthorum/live/live_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('an update from A applied on B gives the text of A', () {
    final a = LiveText('Hello');
    final b = LiveText('Hello');
    final update = a.replace('Hello, world')!;
    expect(b.apply(update)!.text, 'Hello, world');
    expect(b.text, a.text);
    expect(b.apply(update), isNull);
    expect(a.replace(a.text), isNull);
  });

  test('three copies end the same after late, shuffled, repeated updates', () {
    final random = Random(1);
    const start = 'first line\nsecond 🙂 line\n';
    final copies = List.generate(3, (_) => LiveText(start));
    final pending = List.generate(3, (_) => <Uint8List>[]);
    const pieces = ['a', 'b', 'z', ' ', '🙂', '\n'];

    void deliver(int to, int count) {
      pending[to].shuffle(random);
      for (var i = 0; i < count && pending[to].isNotEmpty; i++) {
        final update = pending[to].removeLast();
        copies[to].apply(update);
        if (random.nextInt(4) == 0) copies[to].apply(update);
      }
    }

    for (var round = 0; round < 300; round++) {
      final from = random.nextInt(3);
      // Whole characters only, as an editor changes them.
      final runes = copies[from].text.runes.toList();
      final at = random.nextInt(runes.length + 1);
      if (at < runes.length && random.nextInt(3) == 0) {
        runes.removeAt(at);
      } else {
        runes.insert(at, pieces[random.nextInt(pieces.length)].runes.single);
      }
      final update = copies[from].replace(String.fromCharCodes(runes))!;
      for (var to = 0; to < 3; to++) {
        if (to != from) pending[to].add(update);
      }
      final to = random.nextInt(3);
      deliver(to, random.nextInt(4));
    }
    for (var to = 0; to < 3; to++) {
      deliver(to, pending[to].length);
    }

    expect(copies[1].text, copies[0].text);
    expect(copies[2].text, copies[0].text);
    // No half of a surrogate pair is left alone.
    expect(
      copies[0].text.runes.where((r) => r >= 0xD800 && r <= 0xDFFF),
      isEmpty,
    );
  });

  test('copies made apart from one text hold it once after an exchange', () {
    const start = 'shared start';
    final a = LiveText(start);
    final b = LiveText(start);
    final fromA = a.replace('A: $start')!;
    final fromB = b.replace('$start :B')!;
    a.apply(fromB);
    b.apply(fromA);
    expect(a.text, 'A: shared start :B');
    expect(b.text, a.text);

    // The whole state does the same for a device that missed updates.
    final c = LiveText(start);
    c.apply(a.state());
    expect(c.text, a.text);
  });

  test('two words typed at one place are both kept', () {
    final a = LiveText('say  now');
    final b = LiveText('say  now');
    final fromA = a.replace('say hello now')!;
    final fromB = b.replace('say world now')!;
    a.apply(fromB);
    b.apply(fromA);
    expect(a.text, b.text);
    expect(a.text, contains('hello'));
    expect(a.text, contains('world'));
  });

  test('moved keeps the caret on its character', () {
    final a = LiveText('abc def');
    final b = LiveText('abc def');
    // Caret before "def".
    final before = b.apply(a.replace('abc XY def')!)!;
    expect(before.moved(4), 7);
    // An insert after the caret leaves it alone.
    final after = b.apply(a.replace('abc XY def!')!)!;
    expect(after.moved(4), 4);
    // A delete before it pulls it back.
    final removed = b.apply(a.replace('XY def!')!)!;
    expect(removed.moved(7), 3);
  });
}
