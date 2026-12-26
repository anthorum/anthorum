import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_repo_map/src/repo_map_view.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

const _repo = GitHubRepoRef('berlogabob', 'flutter-FlowGroove-app');

/// A FlowGroove-like map: more areas than the graph draws one by one.
RepoMap _map() {
  const areas = [
    ('test', 379, 'dart'),
    ('lib/services', 130, 'dart'),
    ('lib/widgets', 93, 'dart'),
    ('lib/screens', 91, 'dart'),
    ('functions', 83, 'javascript'),
    ('scripts', 78, 'shell'),
    ('lib/models', 57, 'dart'),
    ('ios', 54, 'swift'),
  ];
  final all = [
    ...areas,
    for (var i = 0; i < 20; i++) ('tools/t$i', 1, 'python'),
  ];
  final files = <RepoFile>[
    for (final (id, n, lang) in all)
      for (var i = 0; i < n; i++)
        RepoFile(path: '$id/f$i.x', lang: lang, lines: 100, area: id),
  ];
  return RepoMap(
    repo: _repo.slug,
    commit: '2cfd2a0b20ac8ac1a2fa07c49493942ea641a85e',
    inputSha: 'x',
    at: '2026-12-13',
    readme: 'README.md',
    files: files,
    areas: [
      for (final (id, n, lang) in all)
        RepoArea(id: id, files: n, lines: n * 100, langs: {lang: n}),
    ],
    areaEdges: const [
      RepoAreaEdge('test', 'lib/models', 223),
      RepoAreaEdge('test', 'lib/services', 158),
      RepoAreaEdge('lib/screens', 'lib/widgets', 64),
    ],
    external: const {},
    change: RepoMapChange(
      from: '9f3c1e7d',
      added: const ['lib/services/audio/stem_mixer.dart'],
      removed: const [],
      changed: const ['lib/screens/setlist_screen.dart'],
      addedCount: 3,
      removedCount: 1,
      changedCount: 12,
      areasAdded: const ['lib/audio'],
    ),
  );
}

Map<String, Object?> _spec(String frame, Brightness brightness) =>
    (jsonDecode(
              File(
                'design/figcraft/specs/${frame}_${brightness.name}.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, Object?>();

Set<String> _drift(String frame) =>
    ((((jsonDecode(File('design/screens.json').readAsStringSync())
                            as Map)['frames']
                        as Map)[frame]
                    as Map)['knownDrift']
                as List? ??
            const [])
        .cast<String>()
        .toSet();

Future<void> _pump(
  WidgetTester tester,
  Brightness brightness, {
  List<RepoFileMention> named = const [],
}) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: anthorumTheme(brightness),
      home: Scaffold(
        appBar: AppBar(title: Text(_repo.slug)),
        body: RepoMapView(
          repo: _repo,
          map: _map(),
          named: named,
          now: () => DateTime(2026, 12, 22),
          notes: const [
            NoteRef(
              id: 'n',
              path: 'notes/flowgroove.typ',
              title: 'flowgroove',
              outgoingLinks: [],
            ),
          ],
          onOpenNote: (_) {},
          onOpenUrl: (_) {},
          onUpdate: (_) async => _map(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// A small made-up project with one unused function and one only a test uses.
RepoMap _codeMap() {
  final files = {
    for (final e in const {
      'lib/main.dart':
          "import 'src/app.dart';\n\nvoid main() {\n  runDemo();\n}\n",
      'lib/src/app.dart':
          'void runDemo() {}\n'
          'void oldExport() {\n  1;\n  2;\n  3;\n  4;\n}\n'
          'void onlyTested() {\n  1;\n  2;\n}\n',
      'test/app_test.dart':
          "import '../lib/src/app.dart';\nvoid main() {\n  onlyTested();\n}\n",
    }.entries)
      e.key: utf8.encode(e.value),
  };
  final map = buildRepoMap(files, repo: 'me/demo', commit: 'abcdef0123456789')
    ..at = '2026-12-22';
  return map..dead = findDeadCode(files, map).certain;
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('repo_map_page_code ${brightness.name} frame', (tester) async {
      tester.view.physicalSize = const Size(360, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: Scaffold(
            appBar: AppBar(title: const Text('me/demo')),
            body: RepoMapView(
              repo: const GitHubRepoRef('me', 'demo'),
              map: _codeMap(),
              now: () => DateTime(2026, 12, 22),
              onOpenUrl: (_) {},
              onUpdate: (_) async => _codeMap(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Code and unused code'));
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(_spec('repo_map_page_code', brightness)),
        brightness: brightness,
        // Beside the title, so read before the line under it.
        unordered: const {'6 lines'},
      );
      expect(result.ok, isTrue, reason: result.toString());
    });

    testWidgets('repo_map_page_note ${brightness.name} frame', (tester) async {
      await _pump(
        tester,
        brightness,
        named: [
          RepoFileMention(_repo.slug, 'test/f3.x', line: 81),
          RepoFileMention(_repo.slug, 'lib/models/f0.x'),
        ],
      );
      final result = compareScreen(
        tester,
        frameDigest(_spec('repo_map_page_note', brightness)),
        brightness: brightness,
        knownDrift: _drift('repo_map_page_note'),
      );
      expect(result.ok, isTrue, reason: result.toString());
    });

    testWidgets('repo_map_page ${brightness.name} frame', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: Scaffold(
            appBar: AppBar(title: Text(_repo.slug)),
            body: RepoMapView(
              repo: _repo,
              map: _map(),
              now: () => DateTime(2026, 12, 22),
              notes: const [
                NoteRef(
                  id: 'n',
                  path: 'notes/flowgroove.typ',
                  title: 'flowgroove',
                  outgoingLinks: [],
                ),
              ],
              onOpenNote: (_) {},
              onOpenUrl: (_) {},
              onUpdate: (_) async => _map(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(_spec('repo_map_page', brightness)),
        brightness: brightness,
        knownDrift: _drift('repo_map_page'),
      );
      expect(result.ok, isTrue, reason: result.toString());
      // The change line opens to the files it names.
      await tester.tap(find.byKey(const Key('repo-map-change')));
      await tester.pumpAndSettle();
      expect(find.text('lib/services/audio/stem_mixer.dart'), findsOneWidget);
    });
  }
}
