import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum_core/anthorum_core.dart' show NoteRef, VaultIndex;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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
  final storage = _MemoryStorage();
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

class _MemoryStorage extends VaultStorage {
  final Map<String, Uint8List> _files = {};
  final Set<String> _directories = {''};

  /// Refuses every write, as a full disk does.
  bool full = false;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (full) throw const FileSystemException('No space left on device');
    _files[path] = Uint8List.fromList(bytes);
  }

  @override
  Future<Uint8List> readBytes(String path) async => _files[path]!;

  @override
  Future<bool> exists(String path) async =>
      _files.containsKey(path) || _directories.contains(path);

  @override
  Future<void> createDirectory(String path) async => _directories.add(path);

  @override
  Future<void> delete(String path) async => _files.remove(path);

  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final bytes = _files[path];
    if (bytes == null) return null;
    return VaultStorageEntry(
      path: path,
      isDirectory: false,
      size: bytes.length,
      modified: DateTime.utc(2026, 7, 14),
    );
  }

  @override
  Future<String> hash(String path) async => '${_files[path]!.length}';

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    final prefix = path.isEmpty ? '' : '$path/';
    bool included(String candidate) =>
        candidate.startsWith(prefix) &&
        candidate != path &&
        (recursive || !candidate.substring(prefix.length).contains('/'));
    return [
      for (final directory in _directories)
        if (included(directory))
          VaultStorageEntry(path: directory, isDirectory: true),
      for (final entry in _files.entries)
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
