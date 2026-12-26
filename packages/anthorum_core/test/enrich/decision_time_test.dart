import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  test('the ledger holds UTC, whatever clock the row was made with', () {
    final now = DateTime(2026, 12, 25, 20, 30);
    String written(String at) => Decision.parseLog(
      encodeDecisions([
        Decision(
          at: at,
          device: 'd',
          item: 'i',
          source: 'audio',
          action: 'accepted',
        ),
      ]),
    ).single.at;
    expect(written(now.toIso8601String()), now.toUtc().toIso8601String());
    expect(
      written('2026-12-25T21:30:00.000+01:00'),
      '2026-12-25T20:30:00.000Z',
    );
    expect(written('2026-12-25'), '2026-12-25');
  });
}
