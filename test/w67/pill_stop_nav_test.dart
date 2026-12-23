import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
// ignore_for_file: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_core/anthorum_core.dart';

Future<void> _emptyStartup() async {}

class _SlowScanStorage extends _FailingStorage {
  Completer<void>? hold;

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    final gate = hold;
    if (gate != null) await gate.future;
    return super.list(path: path, recursive: recursive);
  }
}

void main() {
  FlutterLocalNotificationsPlatform.instance = _FakeNotificationsPlatform();
  testWidgets('a tab switch during the Stop save must not reopen the clock', (
    tester,
  ) async {
    final storage = _SlowScanStorage();
    final vault = Vault.withStorage(storage);
    await tester.runAsync(() => vault.ensureCreated());
    var source =
        '#import "/_system/tylog.typ" as tylog\n\n#tylog.task(id: "a", text: "Task a")\n';
    source = setTaskClocked(source, 'a', [
      ClockEntry(
        start: DateTime.now()
            .toUtc()
            .subtract(const Duration(minutes: 5))
            .toIso8601String(),
      ),
    ]);
    await storage.writeText('notes/a.typ', source);
    final index = await tester.runAsync(() => scanVaultStorage(storage));
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = vault;
    home.workspace.index = index;
    home.workspace.replaceNote('notes/a.typ', source);
    home.sourceController.text = source;
    home.richController.loadSource(source);
    home.mode = 'library';
    home.primaryDestination = 2;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    final pill = find.byKey(const ValueKey('task-clock-pill'));
    expect(pill, findsOneWidget);

    storage.hold = Completer<void>();
    unawaited(home.workspace.refreshIndex(always: true) as Future<void>);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.tap(
      find.descendant(of: pill, matching: find.byTooltip('Stop timer')),
    );
    Future<void> settle(int n) async {
      for (var i = 0; i < n; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await settle(5);
    for (final label in ['Library', 'Journal', 'Library']) {
      final tab = find.text(label);
      if (tab.evaluate().isNotEmpty) await tester.tap(tab.last);
      await settle(5);
    }
    expect(pill, findsNothing);
    storage.hold!.complete();
    await settle(40);
    await tester.pumpAndSettle();
    final written = utf8.decode(await storage.readBytes('notes/a.typ'));
    expect(ClockEntry.latestRunning(taskClocked(written, 'a')), isNull);
    expect(pill, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}

class _FailingStorage extends VaultStorage {
  final Map<String, Uint8List> _files = {};
  final Set<String> _directories = {''};

  bool failWrites = false;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (failWrites && path.endsWith('.typ')) {
      throw const FileSystemException('injected write failure');
    }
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
  Future<String> hash(String path) async =>
      sha256.convert(_files[path]!).toString();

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

class _FakeNotificationsPlatform extends FlutterLocalNotificationsPlatform
    with MockPlatformInterfaceMixin {
  @override
  Future<void> cancelAll() async {}
}
