import 'dart:convert';
// ignore_for_file: depend_on_referenced_packages
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/search_index.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show extensionSettingsPath, optionalBuiltInExtensions;
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';

Future<void> emptyStartup() async {}

Future<dynamic> mount(WidgetTester tester, GatedStorage storage) async {
  await storage.writeText('notes/current.typ', 'Original');
  // Every extension on, as the vault's own choice: these tests walk the
  // full app (CX.3).
  await storage.writeText(
    extensionSettingsPath,
    jsonEncode({
      'enabled': {for (final id in optionalBuiltInExtensions.keys) id: true},
      'inferred': 1,
    }),
  );
  await tester.pumpWidget(
    const MaterialApp(home: HomeScreen(startup: emptyStartup)),
  );
  await tester.pumpAndSettle();
  final dynamic home = tester.state(find.byType(HomeScreen));
  home.workspace.vault = Vault.withStorage(storage);
  home.workspace.enabledExtensions.value = optionalBuiltInExtensions.keys
      .toSet();
  home.workspace.index = const VaultIndex(
    notesByPath: {},
    backlinksByTarget: {},
  );
  home.workspace.replaceNote('notes/current.typ', 'Original');
  home.sourceController.text = 'Original';
  home.richController.loadSource('Original');
  home.workspace.notifyListeners();
  await tester.pump();
  return home;
}

Future<dynamic> mountToday(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final home = await mount(tester, GatedStorage());
  const path = 'daily/2026/10/2026-10-14.typ';
  await home.workspace.vault.storage.writeText(path, 'Original');
  home.workspace.replaceNote(path, 'Original');
  home.workspace.notifyListeners();
  await tester.pumpAndSettle();
  return home;
}

void dirty(dynamic home) {
  home.sourceController.text = 'Unsaved edit';
  home.workspace.edit('Unsaved edit');
}

Future<void> selectLibraryTab(WidgetTester tester, String label) async {
  final item = find.byKey(ValueKey('library-kind-$label'));
  // In the row, or else under More.
  if (item.evaluate().isEmpty) {
    await tester.tap(find.byKey(const Key('kind-menu')));
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(item);
  await tester.tap(item);
  await tester.pumpAndSettle();
  expect(find.widgetWithText(TextButton, label), findsOneWidget);
}

Future<void> prepareSearchResult(dynamic home) async {
  final storage = home.workspace.vault.storage as GatedStorage;
  await storage.writeText('notes/cervejaria.typ', 'cervejaria');
  await storage.writeText(
    'notes/run.typ',
    '#show: tylog.note.with(id: "run", title: "Пробежка")\n',
  );
  await storage.writeText(
    'daily/2023/04/2023-04-01.typ',
    '#show: tylog.note.with(id: "2023-04-01", title: "2023-04-01", kind: "daily")\n'
        '- #tylog.ref-note("Пробежка")[Пробежка]\n',
  );
  final index = VaultIndex(
    notesByPath: {
      'notes/cervejaria.typ': const NoteRef(
        id: 'cervejaria',
        path: 'notes/cervejaria.typ',
        title: 'Cervejaria',
        outgoingLinks: [],
      ),
      'notes/run.typ': const NoteRef(
        id: 'run',
        path: 'notes/run.typ',
        title: 'Пробежка',
        outgoingLinks: [],
      ),
      'daily/2023/04/2023-04-01.typ': const NoteRef(
        id: '2023-04-01',
        path: 'daily/2023/04/2023-04-01.typ',
        title: '2023-04-01',
        kind: 'daily',
        outgoingLinks: ['Пробежка'],
      ),
    },
    backlinksByTarget: const {},
  );
  home.workspace.index = index;
  home.workspace.searchIndex.replaceWith(
    await PkmsSearchIndex.buildStorage(storage, index),
  );
  home.workspace.searchReady = true;
  home.workspace.notifyListeners();
}

class GatedStorage extends VaultStorage {
  final Map<String, Uint8List> files = {};
  final Set<String> _directories = {''};

  bool failWrites = false;
  Future<void>? writeGate;
  Future<void>? readGate;
  Future<void>? listGate;
  String? gatedReadPath;
  int blockedWrites = 0;
  int blockedReads = 0;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (path == 'notes/current.typ' && writeGate != null) {
      blockedWrites++;
      await writeGate;
    }
    if (failWrites && path.endsWith('.typ')) {
      throw const FileSystemException('injected write failure');
    }
    files[path] = Uint8List.fromList(bytes);
  }

  @override
  Future<Uint8List> readBytes(String path) async {
    if (path == gatedReadPath && readGate != null) {
      blockedReads++;
      await readGate;
    }
    return files[path]!;
  }

  @override
  Future<bool> exists(String path) async =>
      files.containsKey(path) || _directories.contains(path);

  @override
  Future<void> createDirectory(String path) async => _directories.add(path);

  @override
  Future<void> delete(String path) async => files.remove(path);

  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final bytes = files[path];
    if (bytes == null) return null;
    return VaultStorageEntry(
      path: path,
      isDirectory: false,
      size: bytes.length,
      modified: DateTime.utc(2026, 7, 14),
    );
  }

  @override
  Future<String> hash(String path) async =>
      sha256.convert(files[path]!).toString();

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    if (recursive && listGate != null) await listGate;
    final prefix = path.isEmpty ? '' : '$path/';
    bool included(String candidate) =>
        candidate.startsWith(prefix) &&
        candidate != path &&
        (recursive || !candidate.substring(prefix.length).contains('/'));
    return [
      for (final directory in _directories)
        if (included(directory))
          VaultStorageEntry(path: directory, isDirectory: true),
      for (final entry in files.entries)
        if (included(entry.key))
          VaultStorageEntry(
            path: entry.key,
            isDirectory: false,
            size: entry.value.length,
            modified: DateTime.utc(2026, 7, 14),
          ),
    ];
  }
}
