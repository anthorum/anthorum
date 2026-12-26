import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/enrich_ledger_retry.dart';
import 'package:anthorum_core/anthorum_core.dart';

EnrichFeedback event(int number) => EnrichFeedback(
  surface: '$number',
  entity: '',
  accepted: true,
  note: '',
  at: '',
);

String surface(String row) => (jsonDecode(row) as Map)['surface'] as String;

void main() {
  test(
    'retries unwritten events before new events and clears on success',
    () async {
      final retry = EnrichLedgerRetry();
      final written = <String>[];
      final failure = StateError('failed');
      final error = await retry.append(
        'ledger',
        [event(1), event(2), event(3)],
        (row) async {
          if (surface(row) == '2') throw failure;
          written.add(surface(row));
        },
      );
      expect(error, same(failure));
      expect(written, ['1']);

      expect(
        await retry.append('other', [event(9)], (row) async {
          written.add(surface(row));
        }),
        isNull,
      );
      expect(
        await retry.append('ledger', [event(4)], (row) async {
          written.add(surface(row));
        }),
        isNull,
      );
      expect(written, ['1', '9', '2', '3', '4']);

      await retry.append('ledger', [event(5)], (row) async {
        written.add(surface(row));
      });
      expect(written, ['1', '9', '2', '3', '4', '5']);
    },
  );

  test('caps pending events at 500 by dropping the oldest', () async {
    final retry = EnrichLedgerRetry();
    await retry.append('ledger', [for (var i = 0; i < 503; i++) event(i)], (
      row,
    ) async {
      throw StateError('failed');
    });
    final written = <String>[];
    await retry.append('ledger', [], (row) async => written.add(surface(row)));
    expect(written, [for (var i = 3; i < 503; i++) '$i']);
  });
}
