import 'dart:io';

import 'package:anthorum/app_mobile/audio_flow.dart';
import 'package:anthorum/app_mobile/enrich_flow.dart';
import 'package:anthorum/app_mobile/graph_flow.dart';
import 'package:anthorum/app_mobile/incoming_flow.dart';
import 'package:anthorum/app_mobile/proposals_flow.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/enrich.dart';
import 'package:anthorum_core/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'memory_vault.dart';

/// A workspace over a vault in memory that never scans.
class StillWorkspace extends WorkspaceController {
  StillWorkspace(MemoryVault storage) : super(taskScheduler: TaskScheduler()) {
    vault = Vault.withStorage(storage);
    entry = const VaultEntry(id: 'v', name: 'V', path: '');
  }

  @override
  Future<void> refreshIndex({
    bool updateStatus = true,
    bool always = false,
  }) async {}

  // No server here: the timer of a sync would outlive the test.
  @override
  void queueCloudSync() {}
}

/// The home screen as one flow sees it, without the app around it.
class FlowHost
    implements AudioHost, EnrichHost, GraphHost, IncomingHost, ProposalsHost {
  FlowHost(this.context, this.workspace);

  @override
  BuildContext context;
  @override
  final WorkspaceController workspace;
  @override
  final Map<String, Future<void>> attachTasks = {};
  @override
  Future<void> enrichLedgerWrite = Future.value();
  @override
  final VaultRegistry vaultRegistry = VaultRegistry(
    File('unused-vaults.json'),
    [],
    '',
    deviceId: 'dev1',
  );

  @override
  final Map<String, File> pendingAttach = {};

  /// What [failed] was told.
  final failures = <String>[];

  /// The page [createEntity] makes, and what [acceptEnrich] throws per page.
  NoteRef? made;
  final linkFaults = <String, Object>{};
  final unlinked = <String>{};

  /// What happens to the vault before a link is made.
  Future<void> Function()? beforeLink;
  Object? ledgerFault;

  @override
  bool get mounted => context.mounted;
  @override
  bool get onDevice => false;
  @override
  bool get dirty => false;
  @override
  void rebuild(VoidCallback fn) => fn();
  @override
  String currentSource() => '';
  @override
  Future<void> refreshNoteAssets(String source, {bool force = false}) async {}
  @override
  void failed(String doing, Object error, StackTrace stack) =>
      failures.add(doing);
  @override
  Future<NoteRef?> createEntity({
    String? initialName,
    String? initialKind,
    List<String> partOf = const [],
  }) async => made;
  @override
  Future<bool> acceptEnrich(
    String path,
    EnrichMention mention,
    NoteRef target, {
    bool refresh = true,
  }) async {
    await beforeLink?.call();
    if (linkFaults[path] case final fault?) throw fault;
    return !unlinked.contains(path);
  }

  @override
  Future<void> appendEnrichLedger(
    Vault v,
    String directory,
    String device,
    List<EnrichFeedback> events,
  ) async {
    if (ledgerFault case final fault?) throw fault;
  }

  /// The suggested link that the graph shows.
  EnrichDecision? suggested;

  @override
  EnrichDecision? pendingEnrichDecision(String from, String to) => suggested;
  @override
  Future<void> enrichOnce(
    Future<void> Function() action, {
    bool wait = false,
    void Function()? onBusy,
  }) => action();
  @override
  Future<void> rejectEnrich(
    String path,
    EnrichMention mention,
    NoteRef target,
  ) => acceptEnrich(path, mention, target);
  @override
  bool get awaitingNotes => false;
  @override
  void forgetEnrichMemory({bool pages = false}) {}
  @override
  Future<EnrichMentions?> readMentions(Vault v, String path) async => null;
  @override
  Future<void> refreshEnrichDay(String path) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// An empty page that gives the flows a context to speak in.
Future<FlowHost> flowHost(
  WidgetTester tester,
  WorkspaceController workspace,
) async {
  late BuildContext context;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (inside) {
            context = inside;
            return const SizedBox();
          },
        ),
      ),
    ),
  );
  return FlowHost(context, workspace);
}
