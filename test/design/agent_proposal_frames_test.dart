import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/agent_proposal_tile.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

Map<String, Object?> _spec(Brightness brightness) =>
    (jsonDecode(
              File(
                'design/figcraft/specs/incoming_agent_changes_${brightness.name}.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, Object?>();

AgentProposal _proposal(
  String title,
  String client,
  String before,
  String after,
) => AgentProposal(
  id: title,
  at: '2026-12-25T10:00:00Z',
  tool: 'edit_note',
  client: client,
  title: title,
  edits: [AgentEdit.between('notes/a.typ', before, after)],
);

void main() {
  final proposals = [
    (
      _proposal(
        'Garden',
        'claude-code',
        '== Costs\nAbout 120.\nEnd.\n',
        '== Costs\nAbout 140.\nEnd.\n',
      ),
      true,
    ),
    (_proposal('24 December', 'codex', 'Day.\n', 'Day.\nBuy putty\n'), true),
    (_proposal('Order list', 'codex', 'One pane\n', 'Two panes\n'), false),
  ];

  test('the second line says what happens, who asks and the first words', () {
    expect(
      agentProposalSubtitle(
        _proposal('A', 'codex', 'Keep.\nGone.\nEnd.\n', 'Keep.\nEnd.\n'),
      ),
      'Remove · codex',
    );
    expect(
      agentProposalSubtitle(
        AgentProposal(
          id: 'n',
          at: '',
          tool: 'upsert_record',
          client: 'bot',
          title: 'New',
          edits: [AgentEdit.between('notes/n.typ', null, '\n= Hello\n')],
        ),
      ),
      'New page · bot · = Hello',
    );
  });

  for (final brightness in Brightness.values) {
    testWidgets('incoming_agent_changes ${brightness.name} frame', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final decided = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: Scaffold(
            body: ListView(
              children: [
                for (final (proposal, open) in proposals)
                  AgentProposalTile(
                    proposal: proposal,
                    open: open,
                    onAccept: () => decided.add('accept ${proposal.title}'),
                    onReject: () => decided.add('reject ${proposal.title}'),
                  ),
              ],
            ),
          ),
        ),
      );
      // A tap shows the whole text.
      expect(find.text('About 120.'), findsNothing);
      await tester.tap(find.text('Garden'));
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(_spec(brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      // The page that changed since can only be rejected.
      expect(find.byTooltip('Accept change'), findsNWidgets(2));
      await tester.tap(find.byTooltip('Accept change').first);
      await tester.tap(find.byTooltip('Reject change').last);
      expect(decided, ['accept Garden', 'reject Order list']);
    });
  }
}
