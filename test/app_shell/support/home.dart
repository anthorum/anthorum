import 'dart:async';
import 'dart:io';
// ignore_for_file: depend_on_referenced_packages

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/main.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/scanner.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import '../../support/memory_vault.dart';

Future<void> setViewMode(WidgetTester tester, String mode) async {
  await tester.tap(find.byTooltip('Read or edit'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(mode).last);
  await tester.pump();
}

Future<void> openSource(WidgetTester tester) => setViewMode(tester, 'Source');

Future<(MemoryVault, dynamic)> mountTaskTimers(
  WidgetTester tester, {
  List<ClockEntry> clocked = const [],
  MemoryVault? existing,
  bool wide = false,
}) async {
  if (wide) {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }
  final storage = existing ?? MemoryVault();
  final vault = Vault.withStorage(storage);
  await tester.runAsync(() => vault.ensureCreated());
  if (existing == null) {
    final day = DateTime.now().toIso8601String().split('T').first;
    for (final id in ['a', 'b', 'c']) {
      var source =
          '#import "/_system/tylog.typ" as tylog\n\n#tylog.task(id: "$id", text: "Task $id", due: "$day", '
          'recurrence: "RRULE:FREQ=WEEKLY;COUNT=1", completed: ("2026-10-01T09:00:00Z",), '
          'properties: (other: "Кириллица",))\n';
      if (id == 'a') source = setTaskClocked(source, id, clocked);
      await storage.writeText('notes/$id.typ', source);
    }
  }
  final index = await tester.runAsync(() => scanVaultStorage(storage));
  await tester.pumpWidget(
    const MaterialApp(home: HomeScreen(startup: emptyStartup)),
  );
  await tester.pumpAndSettle();
  final dynamic home = tester.state(find.byType(HomeScreen));
  home.workspace.vault = vault;
  home.workspace.index = index;
  final source = await storage.readText('notes/a.typ');
  home.workspace.replaceNote('notes/a.typ', source);
  home.sourceController.text = source;
  home.richController.loadSource(source);
  home.mode = 'library';
  home.primaryDestination = 2;
  home.workspace.notifyListeners();
  await tester.pumpAndSettle();
  if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
    await tester.tap(find.byKey(const Key('kind-menu')));
  }
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('library-kind-Tasks')));
  await tester.pumpAndSettle();
  return (storage, home);
}

class DelayedStorage extends MemoryVault {
  Future<void>? readGate;
  String? gatedPath;
  Future<void>? existsGate;
  bool gateNextExists = false;

  @override
  Future<Uint8List> readBytes(String path) async {
    final gate = path == gatedPath ? readGate : null;
    if (gate != null) {
      readGate = null;
      await gate;
    }
    return super.readBytes(path);
  }

  @override
  Future<bool> exists(String path) async {
    final gate = gateNextExists ? existsGate : null;
    if (gate != null) {
      gateNextExists = false;
      await gate;
    }
    return super.exists(path);
  }
}

class GatedScanStorage extends MemoryVault {
  Future<void>? listGate;
  bool gateNextList = false;
  int listCalls = 0;

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    listCalls++;
    final gate = gateNextList && recursive ? listGate : null;
    if (gate != null) {
      gateNextList = false;
      await gate;
    }
    return super.list(path: path, recursive: recursive);
  }
}

Future<void> emptyStartup() async {}

Future<void> openEditorVault(WidgetTester tester) async {
  final dynamic home = tester.state(find.byType(HomeScreen));
  home.workspace.vault = Vault.withStorage(MemoryVault());
  home.workspace.index = const VaultIndex(
    notesByPath: {},
    backlinksByTarget: {},
  );
  home.workspace.replaceNote('notes/test.typ', '');
  await tester.pump();
}

class GatedProxyHttp implements HttpClient {
  GatedProxyHttp({
    this.status = 530,
    this.blockMethod,
    this.stallFailureBody = false,
  });
  final bool stallFailureBody;
  final body = StreamController<List<int>>();
  final String? blockMethod;
  final int status;
  final started = Completer<void>();
  final release = Completer<void>();
  int completed = 0;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      ProxyRequest(this, method);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class ProxyHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class ProxyRequest implements HttpClientRequest {
  ProxyRequest(this.http, this.method);
  @override
  final String method;
  final GatedProxyHttp http;
  @override
  final headers = ProxyHeaders();
  @override
  Future<HttpClientResponse> close() async {
    if (http.blockMethod != null && method != http.blockMethod) {
      return ProxyResponse(405);
    }
    if (!http.started.isCompleted) http.started.complete();
    await http.release.future;
    http.completed++;
    return ProxyResponse(
      http.status,
      http.stallFailureBody ? http.body.stream : null,
    );
  }

  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.drain<void>();
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class ProxyResponse extends Stream<List<int>> implements HttpClientResponse {
  ProxyResponse(this.statusCode, [this.body]);
  final Stream<List<int>>? body;
  @override
  final int statusCode;
  @override
  final headers = ProxyHeaders();
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => (body ?? const Stream<List<int>>.empty()).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
