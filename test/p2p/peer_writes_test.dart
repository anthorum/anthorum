import 'package:anthorum/p2p/peer_writes.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a burst of writes is handed over once, with its files', () async {
    final taken = <Set<String>>[];
    final writes = PeerWrites((paths) async => taken.add(paths));
    writes
      ..add('notes/a.typ')
      ..add('notes/b.typ')
      ..add('notes/a.typ');
    expect(taken, isEmpty);
    await Future<void>.delayed(
      PeerWrites.settle + const Duration(milliseconds: 100),
    );
    expect(taken, [
      {'notes/a.typ', 'notes/b.typ'},
    ]);
  });

  test('failed writes are retried with the next burst', () async {
    final taken = <Set<String>>[];
    final writes = PeerWrites((paths) async {
      taken.add(paths);
      if (taken.length == 1) throw StateError('failed');
    });
    writes.add('notes/a.typ');
    await Future<void>.delayed(
      PeerWrites.settle + const Duration(milliseconds: 100),
    );
    writes.add('notes/b.typ');
    await Future<void>.delayed(
      PeerWrites.settle + const Duration(milliseconds: 100),
    );
    expect(taken.last, {'notes/a.typ', 'notes/b.typ'});
  });

  test('a closing vault takes nothing', () async {
    final taken = <Set<String>>[];
    PeerWrites((paths) async => taken.add(paths))
      ..add('notes/a.typ')
      ..cancel();
    await Future<void>.delayed(
      PeerWrites.settle + const Duration(milliseconds: 100),
    );
    expect(taken, isEmpty);
  });
}
