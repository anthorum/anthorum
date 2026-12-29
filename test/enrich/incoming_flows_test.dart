import 'dart:async';
import 'dart:typed_data';

import 'package:anthorum/app_mobile/enrich_flow.dart';
import 'package:anthorum/app_mobile/enrich_view.dart';
import 'package:anthorum/app_mobile/graph_flow.dart';
import 'package:anthorum/app_mobile/incoming_flow.dart';
import 'package:anthorum/app_mobile/proposals_flow.dart';
import 'package:anthorum/incoming_writes.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_ui/graph.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/flow_host.dart';
import '../support/memory_vault.dart';

NoteRef _note(String path, String title, String kind) => NoteRef(
  id: title,
  path: path,
  title: title,
  kind: kind,
  outgoingLinks: const [],
  properties: const {'proposal': 'p1'},
);

class _PageReads extends ReadOnlyVaultStorage {
  _PageReads(super.inner);
  var pages = 0;

  @override
  Future<Uint8List> readBytes(String path) {
    if (path.endsWith('.typ')) pages++;
    return super.readBytes(path);
  }
}

void main() {
  late MemoryVault storage;
  late StillWorkspace workspace;
  setUp(() {
    storage = MemoryVault();
    workspace = StillWorkspace(storage);
  });
  tearDown(() => workspace.dispose());

  group('Undo of a removed event', () {
    const path = 'events/play.typ';
    const text = '#show: tylog.note.with(id: "Play", title: "Play")\n';

    Future<FlowHost> remove(WidgetTester tester) async {
      await storage.writeText(path, text);
      final host = await flowHost(tester, workspace);
      await IncomingFlow(
        host,
      ).decideIncoming(_note(path, 'Play', 'event'), 'removed');
      expect(await storage.exists(path), isFalse);
      await tester.pumpAndSettle();
      return host;
    }

    testWidgets('puts it back', (tester) async {
      await remove(tester);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(await storage.readText(path), text);
    });

    testWidgets('leaves a page that is there again', (tester) async {
      await remove(tester);
      await storage.writeText(path, '$text\nTickets are booked\n');
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(await storage.readText(path), contains('Tickets are booked'));
      expect(find.textContaining('Nothing was changed'), findsOneWidget);
    });

    testWidgets('says when it could not', (tester) async {
      final host = await remove(tester);
      storage.full = true;
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(host.failures, ['put back Play']);
    });
  });

  test('a day with article tags alone is not empty', () {
    expect(nothingFound(noEnrich), isTrue);
    expect(
      nothingFound((
        decisions: const [],
        tags: const [],
        markers: const [],
        loans: const [],
        articleTags: [
          EnrichArticleTag(
            line: 1,
            article: _note('articles/a.typ', 'A', 'article'),
            tag: 'boards',
          ),
        ],
        source: '',
      )),
      isFalse,
    );
  });

  testWidgets('a skipped line stays skipped while its line is there', (
    tester,
  ) async {
    const day = 'daily/2026/10/2026-10-22.typ';
    final enrich = EnrichFlow(await flowHost(tester, workspace));
    await enrich.loadEnrichSkipped(workspace.vault!);
    EnrichView view(String source) => (
      decisions: const [],
      tags: const [],
      markers: const [],
      loans: const [],
      articleTags: const [],
      source: source,
    );
    const key = 'Tea with Ana|willLink:Ana:ana|false';
    enrich.skipLine(workspace.vault!, day, key);

    // Edited: the worker has not read the day again, so there are no cards.
    final edited = view('- Tea with #tylog.ref-note("ana")[Ana]\n- New line');
    enrich.pruneEnrichSkipped(workspace.vault!, day, edited);
    expect(enrich.skippedLines(day), {key});

    enrich.pruneEnrichSkipped(workspace.vault!, day, view('- New line'));
    expect(enrich.skippedLines(day), isEmpty);
    await tester.pump();
  });

  group('a proposed page', () {
    const entity = ProposedEntity(
      key: 'ana',
      name: 'Ana',
      type: 'person',
      typeVotes: {'person': 2},
      notes: {'daily/a.typ', 'daily/b.typ'},
      sources: {'journal'},
      days: {'2026-10-22'},
      surfaces: ['Ana'],
      score: 1,
    );
    final ProposalData data = (
      proposals: const [entity],
      candidates: const [entity],
      mentions: {
        for (final path in entity.notes)
          path: EnrichMentions.tryParse({
            'schema': 1,
            'note': path,
            'content_sha': 'x',
            'mentions': [
              {'surface': 'Ana', 'type': 'person', 'line': 1},
            ],
          })!,
      },
      examples: const {},
    );

    testWidgets('is looked for without reading the pages of every name', (
      tester,
    ) async {
      final pages = [for (var i = 0; i < 60; i++) 'notes/p$i.typ'];
      for (final path in pages) {
        await storage.writeText(path, 'With them');
        await writeEnrichRecord(storage, path, {
          'schema': 1,
          'note': path,
          'content_sha': 'x',
          'mentions': [
            for (var name = 0; name < 40; name++)
              {'surface': 'Person $name', 'type': 'person', 'line': 1},
          ],
        });
      }
      final flow = ProposalsFlow(await flowHost(tester, workspace));
      final counting = _PageReads(storage);
      final data = await flow.loadProposals(
        Vault.withStorage(counting),
        VaultIndex(notesByPath: {}, backlinksByTarget: {}),
      );
      expect(data.candidates, hasLength(40));
      expect(data.proposals, isNotEmpty);
      expect(data.examples.values.toSet(), {'With them'});
      expect(data.examples, hasLength(data.proposals.length));
      // One page for each name that is offered; it was 2,400.
      expect(counting.pages, data.proposals.length);
    });

    testWidgets('is made although one page could not be linked', (
      tester,
    ) async {
      final host = await flowHost(tester, workspace);
      await storage.writeText('daily/a.typ', 'Ana');
      host
        ..made = _note('entities/ana.typ', 'Ana', 'person')
        ..linkFaults['daily/a.typ'] = StateError('disk');
      expect(
        await ProposalsFlow(
          host,
        ).createProposedPage(workspace.vault!, data, entity, 'person'),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(find.text('Could not link Ana in 1 page'), findsOneWidget);
    });

    testWidgets('says once how many pages got no link', (tester) async {
      final host = await flowHost(tester, workspace);
      await storage.writeText('daily/a.typ', 'Ana');
      host
        ..made = _note('entities/ana.typ', 'Ana', 'person')
        ..unlinked.add('daily/a.typ');
      await ProposalsFlow(
        host,
      ).createProposedPage(workspace.vault!, data, entity, 'person');
      await tester.pumpAndSettle();
      expect(find.text('Could not link Ana in 1 page'), findsOneWidget);
    });

    for (final (fault, text) in [
      (true, 'The page was changed'),
      (false, 'Could not link'),
    ]) {
      testWidgets('from the graph says "$text"', (tester) async {
        final host = await flowHost(tester, workspace);
        await storage.writeText('daily/a.typ', 'Ana');
        host
          ..made = _note('entities/ana.typ', 'Ana', 'person')
          ..linkFaults['daily/a.typ'] = StateError('disk')
          ..ledgerFault = fault ? StateError('disk') : null;
        unawaited(
          ProposalsFlow(
            host,
          ).showProposalSheet(workspace.vault!, data, entity, host.context),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Create').last);
        await tester.pumpAndSettle();
        // One message waits behind the other.
        for (
          var i = 0;
          i < 20 && find.textContaining(text).evaluate().isEmpty;
          i++
        ) {
          await tester.pump(const Duration(seconds: 1));
        }
        expect(find.textContaining(text), findsOneWidget);
        expect(host.failures, isEmpty);
        await tester.pumpAndSettle(const Duration(seconds: 5));
      });
    }

    testWidgets('says when only the answer is missing', (tester) async {
      final host = await flowHost(tester, workspace);
      host
        ..made = _note('entities/ana.typ', 'Ana', 'person')
        ..ledgerFault = StateError('disk');
      await expectLater(
        ProposalsFlow(
          host,
        ).createProposedPage(workspace.vault!, data, entity, 'person'),
        throwsA(isA<DecisionNotRecorded>()),
      );
      await tester.pumpAndSettle();
    });
  });

  testWidgets('the graph says when an answer to a link was not saved', (
    tester,
  ) async {
    final host = await flowHost(tester, workspace);
    host
      ..suggested = EnrichDecision(
        const EnrichMention(surface: 'Ana', type: 'person', line: 1),
        EnrichStatus.review,
        [
          EnrichCandidate(
            _note('entities/ana.typ', 'Ana', 'person'),
            1,
            strong: true,
          ),
        ],
      )
      ..linkFaults['daily/a.typ'] = StateError('disk');
    final graph = GraphFlow(host);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              host.context = context;
              return graph.graphPane(null, null);
            },
          ),
        ),
      ),
    );
    await tester.pump();
    final view = tester.widget<GraphView>(find.byType(GraphView));
    for (final answer in [view.onAcceptSuggestion!, view.onRejectSuggestion!]) {
      await answer('daily/a.typ', 'entities/ana.typ');
      await tester.pump();
      expect(find.textContaining('Could not save your answer'), findsOneWidget);
      ScaffoldMessenger.of(host.context).clearSnackBars();
      await tester.pumpAndSettle();
    }
    await tester.pumpWidget(const SizedBox());
  });

  test('a suggestion of an agent is written once accepted', () async {
    await storage.writeText('notes/a.typ', 'Tea\n');
    for (final (text, accept) in [('Milk', true), ('Salt', false)]) {
      final before = await storage.readText('notes/a.typ');
      await saveAgentProposal(
        storage,
        tool: 'edit_note',
        client: 'Test',
        title: text,
        edits: [AgentEdit.between('notes/a.typ', before, '$before$text\n')],
      );
      final proposal = (await waitingAgentProposals(storage)).single;
      expect(
        await decideAgentEdit(
          workspace.vault!,
          workspace,
          'dev1',
          proposal,
          accept,
        ),
        isTrue,
      );
      expect(await waitingAgentProposals(storage), isEmpty);
    }
    expect(await storage.readText('notes/a.typ'), 'Tea\nMilk\n');
  });
}
