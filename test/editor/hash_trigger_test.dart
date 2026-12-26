import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/editor_autocomplete.dart';

void main() {
  group('detectTrigger tag triggers', () {
    test('hash after whitespace triggers a tag', () {
      const text = 'buy #sh';
      final trigger = detectTrigger(text, text.length);

      expect(trigger, isNotNull);
      expect(trigger!.kind, AutocompleteTriggerKind.tag);
      expect(trigger.query, 'sh');
      expect(trigger.start, 4);
    });

    test('hash at start of text triggers a tag', () {
      const text = '#ab';
      final trigger = detectTrigger(text, text.length);

      expect(trigger, isNotNull);
      expect(trigger!.kind, AutocompleteTriggerKind.tag);
      expect(trigger.query, 'ab');
      expect(trigger.start, 0);
    });

    test('hash inside a word does not trigger', () {
      expect(detectTrigger('a#b', 3), isNull);
    });

    test('escaped hash does not trigger', () {
      expect(detectTrigger(r'\#ab', 4), isNull);
    });

    test('hash in a URL fragment does not trigger', () {
      const text = 'https://x.com/#ab';
      expect(detectTrigger(text, text.length), isNull);
    });

    test('space after hash cancels the trigger', () {
      expect(detectTrigger('# ', 2), isNull);
    });
  });
}
