import 'dart:typed_data';

import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_core/anthorum_core.dart' show NoteRef, VaultIndex;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'memory_vault.dart';

/// A phone 360 dp wide with [source] open as notes/2026-03-04.typ.
Future<dynamic> openPage(
  WidgetTester tester, {
  required String? title,
  String source = 'Some words.',
  Map<String, String> files = const {},
  Future<void> Function(String name, Uint8List pdf)? onSharePdf,
}) async {
  tester.view.physicalSize = const Size(360, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  const path = 'notes/2026-03-04.typ';
  final storage = MemoryVault();
  final vault = Vault.withStorage(storage);
  await tester.runAsync(() => vault.ensureCreated());
  await storage.writeText(path, source);
  for (final MapEntry(:key, :value) in files.entries) {
    final parts = key.split('/');
    for (var i = 1; i < parts.length; i++) {
      await storage.createDirectory(parts.take(i).join('/'));
    }
    await storage.writeText(key, value);
  }
  await tester.pumpWidget(
    MaterialApp(
      home: HomeScreen(
        startup: () async {},
        onCompilePdf:
            ({required source, required files, String paper = 'a4'}) async =>
                Uint8List.fromList([1]),
        onSharePdf: onSharePdf,
      ),
    ),
  );
  await tester.pumpAndSettle();
  final dynamic home = tester.state(find.byType(HomeScreen));
  home.workspace.vault = vault;
  home.workspace.index = VaultIndex(
    notesByPath: {
      if (title != null)
        path: NoteRef(
          id: 'page',
          path: path,
          title: title,
          outgoingLinks: const [],
        ),
    },
    backlinksByTarget: const {},
  );
  home.workspace.replaceNote(path, source);
  home.sourceController.text = source;
  home.richController.loadSource(source);
  home.mode = 'normal';
  home.workspace.notifyListeners();
  await tester.pumpAndSettle();
  return home;
}
