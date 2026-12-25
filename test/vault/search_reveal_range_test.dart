import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/search_reveal.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;

void main() {
  test('a word after separate accents is marked at its own place', () {
    final text = unorm.nfd('Ação já é café. ' * 40) + unorm.nfd('Maçã verde');
    for (final query in ['maçã', unorm.nfd('maçã')]) {
      final range = findSearchRevealRange(text, query)!;
      expect(unorm.nfc(range.textInside(text)), 'Maçã');
    }
  });

  test('a long page is searched at once', () {
    final text = '${unorm.nfd('é ' * 60000)}needle';
    final clock = Stopwatch()..start();
    final range = findSearchRevealRange(text, 'needle')!;
    expect(range.textInside(text), 'needle');
    // Reading the start again for every letter took minutes.
    expect(clock.elapsed, lessThan(const Duration(seconds: 10)));
  });
}
