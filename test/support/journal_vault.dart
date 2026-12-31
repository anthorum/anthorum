import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/app_mobile.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'main_places.dart';

Future<void> _emptyStartup() async {}

DateTime daysAgo(int days) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day - days);
}

String dayPath(DateTime day) {
  final iso = isoDay(day);
  return 'daily/${iso.substring(0, 4)}/${iso.substring(5, 7)}/$iso.typ';
}

/// The whole app on its Journal, over a vault in memory. [days] holds the text
/// of a day by how many days ago it was; day 0 is today and made if absent.
Future<(dynamic, MemoryVaultStorage)> openJournal(
  WidgetTester tester, {
  Size size = const Size(360, 800),
  required Map<int, String> days,
  ThemeData? theme,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final storage = MemoryVaultStorage();
  final notes = <String, NoteRef>{};
  for (final MapEntry(key: ago, value: text) in days.entries) {
    final day = daysAgo(ago), path = dayPath(day);
    await storage.writeText(path, text);
    notes[path] = NoteRef(
      id: isoDay(day),
      path: path,
      title: isoDay(day),
      date: isoDay(day),
      kind: 'daily',
      outgoingLinks: const [],
    );
  }
  await storage.writeText('notes/plan.typ', 'The plan');
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      home: const HomeScreen(startup: _emptyStartup),
    ),
  );
  await tester.pumpAndSettle();
  final dynamic home = tester.state(find.byType(HomeScreen));
  home.workspace.vault = Vault.withStorage(storage);
  home.workspace.index = VaultIndex(
    notesByPath: notes,
    backlinksByTarget: const {},
  );
  home.workspace.notifyListeners();
  await tester.pump();
  await tester.tap(mainPlace('Journal'));
  await tester.pumpAndSettle();
  return (home, storage);
}

class MemoryVaultStorage extends VaultStorage {
  final _files = <String, Uint8List>{};
  final _directories = <String>{''};

  /// Days read so far, without today.
  final dailyReads = <String>{};

  /// Holds back the reads of those days, or only of the day [gatedDay].
  Future<void>? readGate;
  String? gatedDay;

  /// Holds back every write, as a slow folder does.
  Future<void>? writeGate;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (writeGate case final gate?) await gate;
    _files[path] = Uint8List.fromList(bytes);
  }

  @override
  Future<Uint8List> readBytes(String path) async {
    if (path.startsWith('daily/') && path != dayPath(daysAgo(0))) {
      dailyReads.add(path);
      if (gatedDay == null || gatedDay == path) await readGate;
    }
    return _files[path] ??
        (throw FileSystemException('No such file in the test vault', path));
  }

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
  Future<String> hash(String path) async =>
      sha256.convert(_files[path] ?? utf8.encode('')).toString();

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    final prefix = path.isEmpty ? '' : '$path/';
    return [
      for (final directory in _directories)
        if (directory != path &&
            directory.startsWith(prefix) &&
            (recursive || !directory.substring(prefix.length).contains('/')))
          VaultStorageEntry(path: directory, isDirectory: true),
      for (final entry in _files.entries)
        if (entry.key.startsWith(prefix) &&
            (recursive || !entry.key.substring(prefix.length).contains('/')))
          VaultStorageEntry(
            path: entry.key,
            isDirectory: false,
            size: entry.value.length,
            modified: DateTime.utc(2026, 7, 14),
          ),
    ];
  }
}
