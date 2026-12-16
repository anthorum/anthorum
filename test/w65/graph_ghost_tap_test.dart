// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/atlas.dart';
import 'package:anthorum/graph.dart';
import 'package:anthorum/widgets/atlas_bar.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  group('home graph proposals', () {
    testWidgets('shows and opens a proposal from the vault', (tester) async {
      final storage = _MemoryStorage();
      const paths = [
        'daily/2026/10/2026-10-22.typ',
        'daily/2026/10/2026-10-23.typ',
      ];
      for (final path in paths) {
        final source =
            '#show: tylog.note.with(id: "$path", title: "$path", kind: "daily")\n\nStravinsky played.\n';
        await storage.writeText(path, source);
        await storage.writeText(
          enrichMentionsPath(path),
          jsonEncode({
            'schema': 1,
            'note': path,
            'content_sha': enrichContentSha(source),
            'mentions': [
              {'surface': 'Stravinsky', 'type': 'person', 'line': 3},
            ],
          }),
        );
      }
      await tester.pumpWidget(
        const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
      );
      await tester.pump();
      final dynamic home = tester.state(find.byType(HomeScreen));
      home.vaultRegistry = VaultRegistry(
        File('${Directory.systemTemp.path}/unused-vaults.json'),
        [],
        '',
        deviceId: 'dev1',
      );
      home.workspace.vault = Vault.withStorage(storage);
      home.workspace.index = VaultIndex(
        notesByPath: {
          for (final path in paths)
            path: NoteRef(
              id: path,
              path: path,
              title: path,
              kind: 'daily',
              outgoingLinks: const [],
            ),
        },
        backlinksByTarget: const {},
      );
      home.workspace.notifyListeners();
      await tester.pump();
      await tester.tap(find.text('More').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Graph').last);
      await tester.pump();
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 100));
        if (find.byType(GraphView).evaluate().isNotEmpty &&
            tester
                .widget<GraphView>(find.byType(GraphView))
                .graph
                .nodes
                .any((n) => n.noteKind == 'proposed')) {
          break;
        }
      }
      final graph = tester.widget<GraphView>(find.byType(GraphView));
      final ghosts = graph.graph.nodes
          .where((node) => node.noteKind == 'proposed')
          .toList();
      expect(ghosts, hasLength(1));
      graph.onProposedTap!(ghosts.single.path);
      await tester.pumpAndSettle();
      expect(find.byType(ProposedEntitySheet), findsOneWidget);
    });
  });
  group('ghost taps', () {
    testWidgets('opens the proposal sheet and dispatches rejection', (
      tester,
    ) async {
      final entity = ProposedEntity(
        key: 'p',
        name: 'Proposal',
        type: 'person',
        typeVotes: const {'person': 1},
        notes: const {'a.typ'},
        sources: const {'daily'},
        days: const {},
        surfaces: const ['Proposal'],
        score: 1,
      );
      var rejected = false;
      // The sheet's reject button sits below the default 800x600 test surface.
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => GraphView(
                graph: const NoteGraph(
                  nodes: [
                    GraphNode(
                      path: 'proposed:p',
                      title: 'Proposal?',
                      noteKind: 'proposed',
                    ),
                  ],
                  edges: [],
                ),
                currentPath: null,
                onOpenPath: (_) {},
                onProposedTap: (_) => showModalBottomSheet<void>(
                  context: context,
                  builder: (_) => ProposedEntitySheet(
                    entity: entity,
                    mentions: const [],
                    onCreate: (_) {},
                    onReject: () => rejected = true,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final paint = find.byWidgetPredicate(
        (widget) => widget is CustomPaint && widget.painter is GraphPainter,
      );
      final painter =
          tester.widget<CustomPaint>(paint).painter! as GraphPainter;
      final box = tester.renderObject<RenderBox>(paint);
      await tester.tapAt(box.localToGlobal(painter.positions['proposed:p']!));
      await tester.pumpAndSettle();
      expect(find.byType(ProposedEntitySheet), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const ValueKey('proposed-sheet-reject')),
      );
      await tester.tap(find.byKey(const ValueKey('proposed-sheet-reject')));
      expect(rejected, isTrue);
    });
  });
  testWidgets('all proposals switch updates the graph filter', (tester) async {
    var atlas = const AtlasState(map: 'allFiles');
    final proposals = [
      for (var i = 0; i < 12; i++)
        ProposedEntity(
          key: 'p$i',
          name: 'Proposal $i',
          type: 'person',
          typeVotes: const {'person': 1},
          notes: const {'a.typ'},
          sources: const {'daily'},
          days: const {},
          surfaces: ['p$i'],
          score: 1,
        ),
    ];
    final index = VaultIndex(
      notesByPath: {
        'a.typ': NoteRef(
          id: 'a',
          path: 'a.typ',
          title: 'A',
          outgoingLinks: const [],
        ),
      },
      backlinksByTarget: const {},
    );
    int ghosts() => buildAtlasMap(
      atlas,
      index,
      proposed: proposals,
    ).nodes.where((node) => node.noteKind == 'proposed').length;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => AtlasBar(
              atlas: atlas,
              onChanged: (next) => setState(() => atlas = next),
              kinds: const {},
              origins: const {},
              proposalCount: proposals.length,
            ),
          ),
        ),
      ),
    );
    expect(ghosts(), 10);
    await tester.tap(find.byTooltip('Filters'));
    await tester.pumpAndSettle();
    expect(find.text('All proposals (12)'), findsOneWidget);
    await tester.tap(find.text('All proposals (12)'));
    await tester.pumpAndSettle();
    expect(atlas.allProposals, isTrue);
    expect(ghosts(), 12);
  });
}

Future<void> _emptyStartup() async {}

class _MemoryStorage extends VaultStorage {
  final Map<String, Uint8List> _files = {};
  final appended = <String, List<String>>{};

  @override
  Future<void> appendBytes(String path, List<int> bytes) async {
    appended.putIfAbsent(path, () => []).add(utf8.decode(bytes));
    await super.appendBytes(path, bytes);
  }

  final Set<String> _directories = {''};

  @override
  Future<void> createDirectory(String path) async {
    if (path.isEmpty) return;
    final parts = path.split('/');
    for (var i = 1; i <= parts.length; i++) {
      _directories.add(parts.take(i).join('/'));
    }
  }

  @override
  Future<void> delete(String path) async {
    _files.removeWhere((key, _) => key == path || key.startsWith('$path/'));
  }

  @override
  Future<bool> exists(String path) async =>
      _files.containsKey(path) || _directories.contains(path);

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

  @override
  Future<Uint8List> readBytes(String path) async => _files[path]!;

  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final bytes = _files[path];
    if (bytes != null) {
      return VaultStorageEntry(
        path: path,
        isDirectory: false,
        size: bytes.length,
        modified: DateTime.utc(2026, 7, 14),
      );
    }
    return _directories.contains(path)
        ? VaultStorageEntry(path: path, isDirectory: true)
        : null;
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    final slash = path.lastIndexOf('/');
    if (slash > 0) await createDirectory(path.substring(0, slash));
    _files[path] = Uint8List.fromList(bytes);
  }
}
