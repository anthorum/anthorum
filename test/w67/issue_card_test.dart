import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/unified_board.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

const _project = NoteRef(
  id: 'p',
  path: 'notes/p.typ',
  title: 'P',
  outgoingLinks: [],
  kind: 'project',
);
const _log = NoteRef(
  id: 'log',
  path: 'notes/log.typ',
  title: 'Log',
  outgoingLinks: [],
);
const _fixit = NoteRef(
  id: '20261102-fixit',
  path: 'notes/fixit.typ',
  title: 'Fixit',
  outgoingLinks: [],
);

Future<void> _board(
  WidgetTester tester,
  List<IssueRef> issues,
  void Function(String) onOpenPath,
) async {
  final dir = await tester.runAsync(
    () => Directory.systemTemp.createTemp('issue-card'),
  );
  if (dir == null) throw StateError('No temp directory');
  addTearDown(() => deleteTempDir(dir));
  // Room for all the columns: one out of view is not built.
  tester.view.physicalSize = const Size(1600, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final vault = Vault(dir);
  final index = VaultIndex(
    notesByPath: {
      for (final n in [_project, _log, _fixit]) n.path: n,
    },
    backlinksByTarget: const {},
    issues: issues,
  );
  await tester.pumpWidget(
    MaterialApp(
      home: UnifiedBoard(
        entity: _project,
        vault: vault,
        index: index,
        setStatus: (_, _) async {},
        mutateNote: (_, _) async => false,
        refreshIndex: () async => index,
        onOpenPath: onOpenPath,
      ),
    ),
  );
  for (var i = 0; i < 100 && find.byType(Card).evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await tester.pump();
  }
}

void main() {
  testWidgets('issue card shows a title, the note title and opens the note (W67.A1-8)', (
    tester,
  ) async {
    String? opened;
    await _board(tester, const [
      IssueRef(
        notePath: 'notes/log.typ',
        line: 3,
        text:
            '- #tylog.ref-note("p")[P] #tylog.ref-note("20261102-fixit")[Fixit] '
            '#metadata(("tylog-issue-status": "doing"))',
        projectId: 'p',
        marker: '20261102-fixit',
        status: 'doing',
      ),
    ], (path) => opened = path);
    expect(find.text('Issue'), findsOneWidget);
    expect(find.text('Log'), findsOneWidget);
    expect(find.text('Fixit'), findsOneWidget);
    expect(find.text('20261102-fixit'), findsNothing);
    await tester.tap(find.text('Issue'));
    await tester.pump();
    expect(opened, 'notes/log.typ');
  });

  testWidgets('an issue with a status the board has no column for is still shown', (
    tester,
  ) async {
    await _board(tester, const [
      IssueRef(
        notePath: 'notes/log.typ',
        line: 5,
        text: '- plain review text',
        projectId: 'p',
        marker: '20261102-fixit',
        status: 'review',
      ),
    ], (_) {});
    expect(find.text('plain review text'), findsOneWidget);
  });
}
