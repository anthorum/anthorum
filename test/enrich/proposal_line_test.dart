import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/widgets/proposed_entities.dart';

void main() {
  group('proposalPlainLine', () {
    test(
      'removes metadata, resolves escapes and unwraps inline references',
      () {
        expect(
          proposalPlainLine(
            r'- 14:38 close\-up of #tylog.ref-note("x")[Vo LTE] bread',
          ),
          'close-up of Vo LTE bread',
        );
      },
    );

    test('unescapes a literal hash', () {
      expect(proposalPlainLine(r'\#tag'), '#tag');
    });

    test('leaves plain text unchanged', () {
      expect(
        proposalPlainLine('A plain proposal line.'),
        'A plain proposal line.',
      );
    });
  });

  group('proposalBoldRange', () {
    test('finds a whole name word', () {
      const line = 'in Lisbon on May 26';
      expect(proposalBoldRange(line, 'Lisbon'), TextRange(start: 3, end: 9));
    });

    test('does not match a name embedded in a handle', () {
      expect(
        proposalBoldRange("account 'paodelo.lisbon' and", 'lisbon'),
        isNull,
      );
    });

    test('does not match a name embedded in an identifier', () {
      expect(proposalBoldRange('@lisbon_x', 'lisbon'), isNull);
    });

    test('does not match a name embedded in a domain', () {
      expect(proposalBoldRange('see lisbon.com', 'lisbon'), isNull);
    });

    test('allows terminal sentence punctuation', () {
      const line = 'Lisbon.';
      expect(proposalBoldRange(line, 'Lisbon'), TextRange(start: 0, end: 6));
    });
  });
}
