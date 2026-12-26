import 'package:anthorum/unused_pictures.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/journal_vault.dart';

const _rain = 'assets/screenshots/2026/10/shot-aaaaaaaaaaaaaaaa.webp';
const _tram = 'assets/screenshots/2026/10/shot-bbbbbbbbbbbbbbbb.webp';
const _boat = 'assets/screenshots/2026/10/shot-cccccccccccccccc.png';

class _LockedPage extends MemoryVaultStorage {
  @override
  Future<String> readText(String path) => path == 'notes/locked.typ'
      ? throw StateError('locked')
      : super.readText(path);
}

Future<void> _pictures(VaultStorage storage) async {
  for (final path in [_rain, _tram, _boat]) {
    await storage.writeBytes(path, [1]);
  }
}

void main() {
  test('only a picture nothing shows is deleted', () async {
    final storage = MemoryVaultStorage();
    await _pictures(storage);
    await storage.writeText('notes/walk.typ', '#image("/$_tram")\n');
    await storage.writeText(
      'boards/plan.board.json',
      '{"cards": [{"path": "$_boat"}]}',
    );
    expect(await deleteUnusedPictures(storage, {_rain, _tram, _boat}), [_rain]);
    expect(await storage.exists(_rain), isFalse);
    expect(await storage.exists(_tram), isTrue);
    expect(await storage.exists(_boat), isTrue);
  });

  test('a page that cannot be read keeps the pictures', () async {
    final storage = _LockedPage();
    await _pictures(storage);
    await storage.writeText('notes/locked.typ', 'x');
    expect(await deleteUnusedPictures(storage, {_rain}), isEmpty);
    expect(await storage.exists(_rain), isTrue);
  });

  test('nothing is deleted once another vault is open', () async {
    final storage = MemoryVaultStorage();
    await _pictures(storage);
    await storage.writeText('notes/walk.typ', 'x');
    await deleteUnusedPictures(storage, {_rain}, stillWanted: () => false);
    expect(await storage.exists(_rain), isTrue);
  });
}
