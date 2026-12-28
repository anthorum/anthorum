import 'package:anthorum/p2p/pairing_code.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a code names its vault and round-trips', () {
    const code = PairingCode(
      'TYLOGabc123',
      vaultName: 'gamedev Scans',
      noteCount: 32,
    );
    final read = PairingCode.parse(code.encode());
    expect(read.node, 'TYLOGabc123');
    expect(read.vaultName, 'gamedev Scans');
    expect(read.noteCount, 32);
    expect(code.encode(), isNot(contains('=')));
  });

  test('a code of a shared vault says which one', () {
    const code = PairingCode('TYLOGx', vaultName: 'Trip', space: 'trip-1');
    expect(PairingCode.parse(code.encode()).space, 'trip-1');
    expect(
      PairingCode.parse(
        const PairingCode('TYLOGx', vaultName: 'Trip').encode(),
      ).space,
      isNull,
    );
  });

  test('a plain node code still pairs', () {
    final read = PairingCode.parse('  TYLOGabc123 \n');
    expect(read.node, 'TYLOGabc123');
    expect(read.vaultName, isNull);
  });

  test('an unreadable vault part is dropped, the node code kept', () {
    final read = PairingCode.parse('TYLOGabc123~%%%not-base64');
    expect(read.node, 'TYLOGabc123');
    expect(read.vaultName, isNull);
    expect(read.noteCount, isNull);
  });

  test('without a vault name the code is the node code alone', () {
    expect(const PairingCode('TYLOGx').encode(), 'TYLOGx');
  });

  test('a code names the people of its shared vault, eight at most', () {
    final code = PairingCode(
      'TYLOGabc',
      vaultName: 'Trip',
      space: 'trip-1',
      people: [for (var i = 0; i < 12; i++) (id: 'p$i', name: 'Person $i')],
    );
    final read = PairingCode.parse(code.encode());
    expect(read.people, code.people.take(8));
    expect(read.space, 'trip-1');
  });
}
