import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

void main() {
  Future<List<HealRecord>> cards(VaultStorage storage) async => openPageCards(
    storage,
    await loadHealLedger(storage),
    now: DateTime(2026, 12, 28),
    device: 'phone',
  );

  test('the articles-off marker is a card (W67.E-14)', () async {
    final dir = await Directory.systemTemp.createTemp('articles-off');
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    await storage.createDirectory('_system');
    await storage.createDirectory('_system/enrich');
    await storage.writeText(articlesOffPath, '{"mode": "off", "links": 3}');
    final card = (await cards(storage)).single;
    expect((card.detector, card.subject), ('articles-off', articlesOffPath));
    expect(card.edits, isEmpty);
  });

  test('no marker gives no card', () async {
    final dir = await Directory.systemTemp.createTemp('articles-on');
    addTearDown(() => deleteTempDir(dir));
    expect(await cards(LocalVaultStorage(dir)), isEmpty);
  });
}
