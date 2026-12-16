import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('creates a record card with fields and methods', () {
    final card = umlClassCard(
      id: 'c1',
      name: 'Animal',
      fields: ['+name: String'],
      methods: ['+eat()'],
    );

    expect(card.type, 'record');
    expect(card.text, 'Animal');
    expect(card.extra['rows'], ['+name: String', '+eat()']);
    expect(card.extra['sections'], [1]);
    expect(card.w, 160);
    expect(card.h, 68);
  });

  test('uses no section divider when only fields are present', () {
    final card = umlClassCard(id: 'c1', name: 'Animal', fields: ['name']);

    expect(card.extra['sections'], isEmpty);
  });

  test('uses no section divider when only methods are present', () {
    final card = umlClassCard(id: 'c1', name: 'Animal', methods: ['eat()']);

    expect(card.extra['sections'], isEmpty);
  });

  test('sizes width from a 40-character name', () {
    final card = umlClassCard(id: 'c1', name: 'A' * 40);

    expect(card.w, 8 * 40 + 24);
  });

  test('uses minimum height when there are no members', () {
    final card = umlClassCard(id: 'c1', name: 'Animal');

    expect(card.h, 48);
  });

  test('keeps the supplied position', () {
    final card = umlClassCard(id: 'c1', name: 'Animal', x: 10, y: 20);

    expect(card.x, 10);
    expect(card.y, 20);
  });

  test('JSON round trip keeps rows and sections', () {
    final card = umlClassCard(
      id: 'c1',
      name: 'Animal',
      fields: ['+name: String'],
      methods: ['+eat()'],
    );
    final roundTripped = BoardCard.fromJson(card.toJson());

    expect(roundTripped.toJson(), card.toJson());
    expect(roundTripped.extra['rows'], ['+name: String', '+eat()']);
    expect(roundTripped.extra['sections'], [1]);
  });
}
