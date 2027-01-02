import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum/app_mobile/enrich_answers_flow.dart';
import 'package:anthorum/app_mobile/enrich_flow.dart';
import 'package:anthorum/app_mobile/enrich_view.dart';
import 'package:anthorum/app_mobile/graph_flow.dart';
import 'package:anthorum/app_mobile/incoming_flow.dart';
import 'package:anthorum/app_mobile/proposals_flow.dart';
import 'package:anthorum/incoming_writes.dart';
import 'package:anthorum/review_queue.dart' show AudioProposal;
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/incoming/did_by_itself.dart';
import 'package:anthorum/widgets/incoming/learned_list.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_ui/graph.dart';
import 'package:anthorum_ui/widgets/proposed_entities.dart' show proposedLines;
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

class _AnswersHost implements EnrichAnswersHost {
  _AnswersHost(this.inner);
  final FlowHost inner;
  final answers = <(String, String, bool)>[];

  @override
  BuildContext get context => inner.context;
  @override
  WorkspaceController get workspace => inner.workspace;
  @override
  Future<EnrichMentions?> readMentions(Vault v, String path) async => null;
  @override
  Future<void> refreshEnrichDay(String path) async {}
  @override
  Future<void> recordEnrichFeedback(
    EnrichMention mention,
    String entity, {
    required String path,
    required bool accepted,
    bool linked = false,
  }) async => answers.add((mention.surface, entity, accepted));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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

  testWidgets('a suggestion for a deleted page can be rejected', (
    tester,
  ) async {
    final flow = IncomingFlow(await flowHost(tester, workspace));
    const proposal = AudioProposal('a:1', 'notes/gone.typ', 'x', 'task', null);
    expect(await flow.decideAudioProposal(proposal, true), isFalse);
    expect(await flow.decideAudioProposal(proposal, false), isTrue);
    final rows = await loadDecisions(storage, includeEnrichment: false);
    expect(
      [for (final row in rows) (row.item, row.action)],
      [('a:1', 'rejected')],
    );
  });

  testWidgets('a tag added by itself is listed once and can be taken back', (
    tester,
  ) async {
    const days = ['daily/a.typ', 'daily/b.typ', 'daily/c.typ'];
    final at = DateTime.now().toUtc().toIso8601String();
    final log = [
      for (final (path, tag) in [
        for (final day in days) (day, 'design'),
        (days.first, 'gone'),
      ])
        EnrichFeedback(
          surface: tag,
          entity: enrichTagEntity(tag),
          accepted: true,
          note: path,
          at: at,
          proposedBy: 'auto',
        ),
    ];
    await storage.writeText(
      '$enrichFeedbackDir/dev1.jsonl',
      [for (final row in log) '${jsonEncode(row.toJson())}\n'].join(),
    );
    workspace.index = VaultIndex(
      notesByPath: {
        for (final day in days)
          day: NoteRef(
            id: day,
            path: day,
            title: day,
            outgoingLinks: const [],
            // Taken off the third day by hand.
            tags: [if (day != days.last) 'design'],
          ),
      },
      backlinksByTarget: const {},
    );
    final removed = <(String, String)>[];
    final restored = <String>[];
    final rows = await didByItself(
      workspace,
      (_) => '',
      (path, tag) async {
        removed.add((path, tag));
        return path != days.first;
      },
      (path, tag) async {
        restored.add(path);
        return path != days.first;
      },
    ).last();
    expect(rows.single.title, 'Tag “design”');
    expect(rows.single.subtitle, startsWith('Added to 2 pages'));
    // A page that could not be written is said.
    expect(await rows.single.takeBack(), contains('1 page'));
    expect(removed, [(days[0], 'design'), (days[1], 'design')]);
    // Undo of that puts it back on the same pages.
    await expectLater(rows.single.restore!(), throwsStateError);
    expect(restored, days.take(2));
    final original = workspace.vault;
    var calls = 0;
    final switched = (await didByItself(
      workspace,
      (_) => '',
      (_, _) async {
        calls++;
        workspace.vault = null;
        return true;
      },
      (_, _) async {
        calls++;
        workspace.vault = null;
        return true;
      },
    ).last()).single;
    expect(await switched.takeBack(), 'Another box is open now');
    expect(calls, 1);
    workspace.vault = original;
    calls = 0;
    await expectLater(switched.restore!(), throwsStateError);
    expect(calls, 1);
    workspace.vault = original;
  });

  testWidgets('an overtaken load cannot restore a removed row', (tester) async {
    workspace.index = VaultIndex(notesByPath: {}, backlinksByTarget: const {});
    final pending = Completer<List<LearnedRow>>();
    var calls = 0;
    final row = LearnedRow(
      LearnedGroup.fixed,
      'one',
      icon: Icons.tag,
      title: 'Tag',
      subtitle: '',
      takeBack: () async => null,
    );
    final learned = Learned(
      workspace,
      did: [
        () {
          calls++;
          return calls == 1 ? pending.future : Future.value([]);
        },
      ],
    );
    // Let the first read reach the controlled callback.
    while (calls == 0) {
      await tester.pump();
    }
    learned.rows = [row];
    learned.remove(row);
    await learned.load();
    pending.complete([row]);
    await tester.pump();
    expect(learned.rows, isEmpty);
    learned.dispose();
  });

  testWidgets('taking a tag back keeps it off', (tester) async {
    await storage.writeText(
      'daily/a.typ',
      '#show: anthorum.note.with(id: "a", title: "a", tags: ("design",))\n',
    );
    final host = _AnswersHost(await flowHost(tester, workspace));
    expect(
      await EnrichAnswersFlow(host).rejectEnrichTag('daily/a.typ', 'design'),
      isTrue,
    );
    expect(await storage.readText('daily/a.typ'), isNot(contains('"design"')));
    expect(host.answers, [('design', 'tag:design', false)]);

    // Undo: it is on the page again, and may be added by itself again.
    expect(
      await EnrichAnswersFlow(host).restoreEnrichTag('daily/a.typ', 'design'),
      isTrue,
    );
    expect(
      scanNote('daily/a.typ', await storage.readText('daily/a.typ')).tags,
      contains('design'),
    );
    expect(host.answers.last, ('design', 'tag:design', true));
  });

  testWidgets('failed tag write does not record an answer', (tester) async {
    await storage.writeText(
      'daily/a.typ',
      '#show: anthorum.note.with(id: "a", title: "a", tags: ("design",))\n',
    );
    final host = _AnswersHost(await flowHost(tester, workspace));
    storage.failNotes = true;
    bool? result;
    try {
      result = await EnrichAnswersFlow(
        host,
      ).rejectEnrichTag('daily/a.typ', 'design');
    } catch (_) {
      // A refused write may propagate the storage error.
    }
    expect(result, isNot(true));
    expect(host.answers, isEmpty);
  });

  testWidgets('a skipped line stays skipped while its line is there', (
    tester,
  ) async {
    const day = 'daily/2026/10/2026-10-22.typ';
    final enrich = EnrichFlow(await flowHost(tester, workspace));
    await enrich.loadEnrichSkipped(workspace.vault!);
    EnrichView view(String source) => (
      decisions: const [],
      markers: const [],
      loans: const [],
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
      final everyone = [for (var i = 0; i < 40; i++) 'Person $i'].join(', ');
      final pages = [for (var i = 0; i < 60; i++) 'notes/p$i.typ'];
      for (final path in pages) {
        await storage.writeText(path, everyone);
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
      expect(data.examples.values.toSet(), {everyone});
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
      await storage.writeText('daily/a.typ', 'Nobody');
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

    testWidgets('shows the line that has the name now, or none', (
      tester,
    ) async {
      for (final (text, line) in [
        ('-\nCoffee with Ana', 'Coffee with Ana'),
        ('-\nCoffee', null),
      ]) {
        await storage.writeText('daily/a.typ', text);
        final lines = await proposedLines(
          entity,
          data.mentions,
          VaultIndex(notesByPath: {}, backlinksByTarget: {}),
          storage.readText,
          limit: 1,
        );
        expect(lines.firstOrNull?.line, line);
      }
    });

    testWidgets('becomes another name of a page, and links to it', (
      tester,
    ) async {
      const header =
          '#import "/_system/anthorum.typ" as anthorum\n\n'
          '#show: anthorum.note.with(id: "fg", title: "FlowGroove", '
          'kind: "project")\n\n';
      final host = await flowHost(tester, workspace);
      await storage.writeText('notes/fg.typ', header);
      const page = NoteRef(
        id: 'fg',
        path: 'notes/fg.typ',
        title: 'FlowGroove',
        kind: 'project',
        outgoingLinks: [],
      );
      workspace.index = VaultIndex(
        notesByPath: {
          for (final other in ['Aardvark', 'Zebra'])
            'notes/$other.typ': _note('notes/$other.typ', other, 'project'),
          page.path: page,
        },
        backlinksByTarget: const {},
      );
      const found = ProposedEntity(
        key: 'flowgrooveapp',
        name: 'flowgroove.app',
        type: 'project',
        typeVotes: {'project': 2},
        notes: {'daily/a.typ', 'daily/b.typ', 'daily/c.typ'},
        sources: {'daily'},
        days: {},
        surfaces: ['flowgroove.app'],
        score: 1,
      );
      // The first two changed since they were read, the third lost the name.
      await storage.writeText(
        'daily/a.typ',
        'New line\nOpened flowgroove.app\n',
      );
      await storage.writeText('daily/b.typ', 'See flowgroove.app today');
      await storage.writeText('daily/c.typ', 'Nothing');
      host.unlinked.addAll(found.notes);
      final data = (
        proposals: const [found],
        candidates: const [found],
        mentions: {
          for (final path in found.notes)
            path: EnrichMentions(
              note: path,
              contentSha: 'old',
              mentions: const [
                EnrichMention(
                  surface: 'flowgroove.app',
                  type: 'project',
                  line: 1,
                ),
              ],
            ),
        },
        examples: const <String, String>{},
      );
      final answer = ProposalsFlow(
        host,
      ).addProposalToPage(workspace.vault!, data, found, host.context);
      await tester.pumpAndSettle();
      // The likely page is the first one.
      expect(
        tester.widget<ListTile>(find.byType(ListTile).first).title,
        isA<Text>().having((text) => text.data, 'title', 'FlowGroove'),
      );
      await tester.tap(find.text('FlowGroove'));
      await tester.pumpAndSettle();
      expect(await answer, isTrue);
      final written = scanNote(page.path, await storage.readText(page.path));
      expect(written.aliases, ['flowgroove.app']);
      const link = '#tylog.ref-note("fg")[flowgroove.app]';
      expect(
        await storage.readText('daily/a.typ'),
        endsWith('New line\nOpened $link\n'),
      );
      expect(
        await storage.readText('daily/b.typ'),
        endsWith('See $link today'),
      );
      expect(
        find.text(
          'flowgroove.app is now another name of FlowGroove. '
          'Linked in 2 of 3 pages',
        ),
        findsOneWidget,
      );
      // With that name the page is known, so it is not proposed again.
      expect(
        proposedEntities(
          data.mentions,
          VaultIndex(
            notesByPath: {page.path: written},
            backlinksByTarget: const {},
          ),
          const [],
        ),
        isEmpty,
      );

      // Undo takes all of it back; what was typed since stays.
      final typed = await storage.readText('daily/a.typ');
      await storage.writeText('daily/a.typ', '${typed}Typed later\n');
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(await storage.readText(page.path), header);
      expect(
        await storage.readText('daily/a.typ'),
        endsWith('New line\nOpened flowgroove.app\nTyped later\n'),
      );
      expect(await storage.readText('daily/b.typ'), 'See flowgroove.app today');
      expect(find.textContaining('Taken back. Incoming asks'), findsOneWidget);
      expect(host.failures, isEmpty);
    });

    testWidgets('undo keeps what came in while it was linked', (tester) async {
      final host = await flowHost(tester, workspace);
      const page = NoteRef(
        id: 'fg',
        path: 'notes/fg.typ',
        title: 'FlowGroove',
        outgoingLinks: [],
      );
      await storage.writeText(
        page.path,
        '#show: anthorum.note.with(id: "fg", title: "FlowGroove")\n\n',
      );
      workspace.index = VaultIndex(
        notesByPath: {page.path: page},
        backlinksByTarget: const {},
      );
      const found = ProposedEntity(
        key: 'flowgrooveapp',
        name: 'flowgroove.app',
        type: 'project',
        typeVotes: {'project': 1},
        notes: {'daily/a.typ'},
        sources: {'daily'},
        days: {},
        surfaces: ['flowgroove.app'],
        score: 1,
      );
      await storage.writeText('daily/a.typ', 'See flowgroove.app today\n');
      final data = (
        proposals: const [found],
        candidates: const [found],
        mentions: const {
          'daily/a.typ': EnrichMentions(
            note: 'daily/a.typ',
            contentSha: 'old',
            mentions: [
              EnrichMention(
                surface: 'flowgroove.app',
                type: 'project',
                line: 1,
              ),
            ],
          ),
        },
        examples: const <String, String>{},
      );
      host.unlinked.add('daily/a.typ');
      // A sync writes the page before its link is made.
      host.beforeLink = () => storage.writeText(
        'daily/a.typ',
        'See flowgroove.app today\nFrom the other phone\n',
      );
      final answer = ProposalsFlow(
        host,
      ).addProposalToPage(workspace.vault!, data, found, host.context);
      await tester.pumpAndSettle();
      await tester.tap(find.text('FlowGroove'));
      await tester.pumpAndSettle();
      expect(await answer, isTrue);
      expect(await storage.readText('daily/a.typ'), contains('ref-note("fg")'));
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(
        await storage.readText('daily/a.typ'),
        endsWith('See flowgroove.app today\nFrom the other phone\n'),
      );
    });

    testWidgets('stays when no page is chosen', (tester) async {
      final host = await flowHost(tester, workspace);
      final answer = ProposalsFlow(
        host,
      ).addProposalToPage(workspace.vault!, data, entity, host.context);
      await tester.pumpAndSettle();
      Navigator.of(host.context).pop();
      await tester.pumpAndSettle();
      expect(await answer, isFalse);
    });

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

  test(
    'a suggestion that the open page holds unsaved counts as written',
    () async {
      const other = 'notes/a.typ', open = 'notes/b.typ';
      for (final path in [other, open]) {
        await storage.writeText(path, 'Tea\n');
      }
      await saveAgentProposal(
        storage,
        tool: 'edit_note',
        client: 'Test',
        title: 'Milk',
        edits: [
          for (final path in [other, open])
            AgentEdit.between(path, 'Tea\n', 'Tea\nMilk\n'),
        ],
      );
      workspace.replaceNote(open, 'Tea\n');
      final proposal = (await waitingAgentProposals(storage)).single;
      storage.refused = open;
      expect(
        await decideAgentEdit(
          workspace.vault!,
          workspace,
          'dev1',
          proposal,
          true,
        ),
        isTrue,
      );
      expect(await storage.readText(other), 'Tea\nMilk\n');
      expect(workspace.source, endsWith('Tea\nMilk\n'));
      storage.refused = null;
      expect(await workspace.save(syncAfter: false), isTrue);
      expect(await storage.readText(open), endsWith('Tea\nMilk\n'));
    },
  );
}
