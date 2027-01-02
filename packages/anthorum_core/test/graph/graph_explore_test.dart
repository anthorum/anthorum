import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

import '../support/cli.dart';

String _note(String id, String title, String body, {String header = ''}) =>
    '#show: tylog.note.with(\n  id: "$id",\n  title: "$title",\n  kind: "note",\n$header)\n\n$body\n';

void main() {
  late Directory temp;
  late LocalVaultStorage storage;
  late String factId;

  Future<ProcessResult> cli(List<String> args) =>
      Process.run(Platform.resolvedExecutable, [cliFile, ...args]);

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('graph_explore_');
    storage = LocalVaultStorage(temp);
    await storage.writeText('.anthorum/settings.json', '{"version":5}');
    final map = buildRepoMap(
      {
        'lib/sync.dart': utf8.encode(
          "import 'package:http/http.dart';\nimport 'util.dart';\nimport 'other.dart';\n\n"
          'class SyncMerge {}\n\nint retries() => helper() + helper2();\n\nint run() =>\n    retries();\n\nfinal SyncMerge? last = null;\n',
        ),
        'lib/util.dart': utf8.encode(
          'int helper() => 1;\n\nint helper2() => 2;\n',
        ),
        'lib/other.dart': utf8.encode('int helper() => 3;\n'),
      },
      repo: 'me/app',
      commit: 'feedbeef00',
    )..at = '2026-12-20';
    await storage.writeText(
      repoMapPath(const GitHubRepoRef('me', 'app')),
      map.encode(),
    );
    await writeRepoMapClaims(storage, map, at: '2026-12-20');
    final notes = {
      'sync-notes': (
        'Sync notes',
        '#tylog.ref-note("design")[D] and [[gone]].',
        '  properties: (github: "me/app",),\n',
      ),
      'design': ('Design doc', 'alias:: Blueprint', ''),
      'log': ('Work log', 'See [[sync-notes]].', ''),
      'retry-a': ('Retry plan A', '', ''),
      'retry-b': ('Retry plan B', '', ''),
      'hub': ('Hub', '', ''),
      for (var i = 1; i <= 40; i++)
        'spoke-${i.toString().padLeft(2, '0')}': ('Spoke $i', '[[hub]]', ''),
    };
    for (final e in notes.entries) {
      await storage.writeText(
        'notes/${e.key}.typ',
        _note(e.key, e.value.$1, e.value.$2, header: e.value.$3),
      );
    }
    await storage.writeBytes(
      AnthorumVaultPaths.index,
      encodeVaultIndexBytes(await scanVaultStorage(storage)),
    );
    final added = await cli([
      'facts', temp.path, 'add', 'Retries stay at 3', //
      '--cite', 'me/app:lib/sync.dart#retries',
    ]);
    expect(added.exitCode, 0, reason: '${added.stderr}');
    factId = (added.stdout as String).split(':').first.trim();
  });
  tearDownAll(() => temp.delete(recursive: true));

  Future<String> explore(
    String what, {
    int depth = 1,
    String? relation,
    int budget = 1500,
  }) => exploreGraph(
    storage,
    what: what,
    depth: depth,
    relation: relation,
    budget: budget,
  );

  group('resolution', () {
    test('exact id, alias, declaration name, file name', () async {
      expect(
        (await explore('me/app:lib/sync.dart#retries')).split('\n')[2],
        startsWith('lib/sync.dart#retries'),
      );
      expect((await explore('Blueprint')).split('\n')[1], startsWith('design'));
      expect(
        (await explore('helper2')).split('\n')[2],
        startsWith('lib/util.dart#helper2'),
      );
      expect(
        (await explore('sync.dart')).split('\n')[2],
        startsWith('lib/sync.dart'),
      );
    });

    test(
      'a path without owner/name resolves in the one map that has it',
      () async {
        final out = await explore('lib/sync.dart#retries');
        expect(out.split('\n')[2], 'lib/sync.dart#retries  declaration');
      },
    );

    test('several matches list candidates and nothing else', () async {
      for (final (what, ids) in [
        ('helper', ['lib/other.dart#helper', 'lib/util.dart#helper']),
        ('retry plan', ['retry-a', 'retry-b']),
      ]) {
        final out = await explore(what);
        final lines = out.trim().split('\n');
        expect(lines.first, 'Several nodes match "$what":');
        expect(lines.last, 'Call explore again with one of these ids');
        expect(
          lines
              .where((l) => l.startsWith('- '))
              .map((l) => l.substring(2).split(' ').first),
          unorderedEquals(ids),
        );
      }
    });

    test('a name that only contains the word is called a guess', () async {
      final one = await explore('Merge');
      expect(one, contains('No node is named "Merge". A guess'));
      expect(one, contains('lib/sync.dart#SyncMerge  declaration'));
      expect(
        await explore('elper'),
        startsWith('No node is named "elper"; these names contain it:'),
      );
      expect(await explore('retries'), isNot(contains('guess')));
    });

    test('unknown name gives the three nearest names', () async {
      final out = (await explore('retriez')).trim();
      expect(out.split('\n'), hasLength(1));
      expect(out, startsWith('Nothing matches "retriez". Nearest names:'));
      expect(out, contains('retries'));
    });
  });

  test(
    'a declaration: freshness, header, decision, groups and markers',
    () async {
      final out = await explore('me/app:lib/sync.dart#retries');
      final lines = out.split('\n');
      expect(lines.first, 'Map of me/app at feedbee, as of 2026-12-20');
      expect(lines[1], 'Ids below are inside me/app:');
      expect(lines[2], 'lib/sync.dart#retries  declaration');
      expect(lines[3], contains('lib/sync.dart:7'));
      expect(out, contains('- [same] Retries stay at 3 · $factId'));
      expect(out, contains('- lib/util.dart#helper2'));
      expect(out, contains('(inferred: by name through an import)'));
      expect(
        out,
        contains('(one of: lib/other.dart#helper, lib/util.dart#helper)'),
      );
      final calledBy = lines.indexOf('called by');
      expect(calledBy, greaterThan(0));
      // At the call (line 10), not at `int run() =>` (line 9).
      expect(lines[calledBy + 1], startsWith('- lib/sync.dart#run  line 10'));
      expect(lines, contains('declared in'));
      expect(
        lines.last,
        matches(RegExp(r'^\d+ claims around this node, \d+ shown$')),
      );
    },
  );

  test('a file, a repository and a note: directions and not found', () async {
    final file = await explore('me/app:lib/sync.dart');
    expect(file, contains('imports\n'));
    // Outside imports: one last line, still counted.
    expect(file, contains('\noutside: http\n'));
    expect(file, isNot(contains('?http')));
    final fileLines = file.split('\n');
    final shown = int.parse(
      RegExp(r'(\d+) shown').firstMatch(fileLines.last)![1]!,
    );
    expect(
      shown,
      fileLines
              .where((l) => l.startsWith('- ') && !l.startsWith('- ['))
              .length +
          1,
    );
    expect(file, contains('declares\n'));
    expect(file, contains('part of\n- me/app'));
    expect(
      await explore('me/app:lib/util.dart'),
      contains('used by app (1)\n- lib/sync.dart'),
    );
    expect(
      await explore('me/app:lib/util.dart', relation: 'imports'),
      contains('imported by\n- lib/sync.dart'),
    );

    final repo = (await explore('me/app')).split('\n');
    // Claims from the code and from a note: both freshness lines.
    expect(repo[0], startsWith('Map of me/app at feedbee'));
    expect(repo[1], startsWith('Vault index as of '));
    expect(repo, containsAll(['has parts', 'subject of']));

    final note = await explore('sync-notes');
    expect(note.split('\n').first, startsWith('Vault index as of '));
    expect(note, contains('links to\n'));
    expect(note, contains('- design'));
    expect(note, contains('- ?gone'));
    expect(note, contains('(not found)'));
    expect(note, contains('linked from\n- log'));
    expect(note, contains('about\n- me/app'));
    expect(note, isNot(contains('One step further')));
    final links = await explore('sync-notes', relation: 'links_to');
    expect(links, isNot(contains('about\n')));
    expect(links, contains('linked from'));
  });

  test('a type lists who uses it, at the line of the use (GF.7b)', () async {
    final out = await explore('me/app:lib/sync.dart#SyncMerge');
    expect(out, contains('type used by\n- lib/sync.dart#last  line 12'));
  });

  test('a file lists its users through parts and exports (FAST.52)', () async {
    final dir = await Directory.systemTemp.createTemp('explore_users_');
    addTearDown(() => dir.delete(recursive: true));
    final vault = LocalVaultStorage(dir);
    await vault.writeText('.anthorum/settings.json', '{"version":5}');
    final map = buildRepoMap({
      for (final e in {
        'lib/app.dart':
            "import 'core.dart';\n\npart 'app_flow.dart';\n\n"
            'class App {\n  void go() {\n    openBook();\n    trim();\n  }\n}\n',
        'lib/app_flow.dart':
            "part of 'app.dart';\n\nextension Flow on App {\n  void openBook() {}\n}\n",
        'lib/core.dart': "export 'words.dart';\n",
        'lib/words.dart': 'void trim() {}\n',
        'tool/count.dart':
            "import '../lib/core.dart';\n\nvoid main() {\n  trim();\n}\n",
        'test/words_test.dart':
            "import '../lib/core.dart';\n\nvoid main() {\n  trim();\n}\n",
      }.entries)
        e.key: utf8.encode(e.value),
    }, repo: 'me/app')..at = '2026-12-20';
    await vault.writeText(
      repoMapPath(const GitHubRepoRef('me', 'app')),
      map.encode(),
    );
    await writeRepoMapClaims(vault, map, at: '2026-12-20');
    final part = await exploreGraph(vault, what: 'lib/app_flow.dart');
    expect(part, contains('used by app (1)\n- lib/app.dart\n'));
    expect(part, contains('part of the library\n- lib/app.dart'));
    final words = await exploreGraph(vault, what: 'lib/words.dart');
    expect(words, contains('tests that reach it: 1'));
    expect(words, contains('used by app (1)\n- lib/app.dart\n'));
    expect(words, contains('used by tools (1)\n- tool/count.dart\n'));
    expect(words, contains('used by tests (1)\n- test/words_test.dart\n'));
    expect(words, contains('exported by\n- lib/core.dart'));
  });

  test('a member by its bare name, with who uses it (FAST.51)', () async {
    final dir = await Directory.systemTemp.createTemp('explore_members_');
    addTearDown(() => dir.delete(recursive: true));
    final vault = LocalVaultStorage(dir);
    await vault.writeText('.anthorum/settings.json', '{"version":5}');
    final map = buildRepoMap({
      'lib/a.dart': utf8.encode(
        "import 'b.dart';\n\nvoid go() {\n  Peers().syncAll();\n  print(limit);\n}\n",
      ),
      'lib/b.dart': utf8.encode(
        'const limit = 2;\n\nclass Peers {\n  void syncAll() {}\n}\n',
      ),
    }, repo: 'me/app')..at = '2026-12-20';
    await vault.writeText(
      repoMapPath(const GitHubRepoRef('me', 'app')),
      map.encode(),
    );
    await writeRepoMapClaims(vault, map, at: '2026-12-20');
    final member = await exploreGraph(vault, what: 'syncAll');
    expect(member, contains('method Peers.syncAll'));
    expect(member, contains('called by'));
    expect(member, contains('lib/a.dart#go  line 4'));
    expect(
      await exploreGraph(vault, what: 'limit'),
      allOf(contains('read by'), contains('lib/a.dart#go  line 5')),
    );
    expect(
      await exploreGraph(vault, what: 'Peers'),
      contains('members: syncAll'),
    );
  });

  test('free text: word matches, marked as not graph facts (GF.7b)', () async {
    final out = await explore('how many retries does sync do');
    expect(out, startsWith('No node is named'));
    expect(out, contains('Word matches (not graph facts):'));
    expect(out, contains('lib/sync.dart#retries'));
    expect(
      out.split('\n').where((l) => l.startsWith('- ')).length,
      lessThanOrEqualTo(5),
    );
    expect(await explore('zebra quantum'), startsWith('Nothing matches'));
  });

  test('depth 2 adds one step further', () async {
    final out = await explore('sync-notes', depth: 2);
    expect(out, contains('One step further:'));
    expect(out, contains('- me/app:'));
  });

  test('budget never cuts a line, groups end with how many more', () async {
    final out = await explore('hub', budget: 200);
    expect(out.length, lessThanOrEqualTo(800));
    final lines = out.split('\n');
    for (final line in lines.where((l) => l.startsWith('- '))) {
      expect(
        line,
        matches(RegExp(r'^- spoke-\d\d(  notes/spoke-\d\d\.typ)?$')),
      );
    }
    expect(
      out,
      matches(RegExp(r'\.\.\. \d+ more \(ask with relation=links_to\)')),
    );
    expect(
      lines.last,
      matches(RegExp(r'^40 claims around this node, \d+ shown$')),
    );
    final shown = int.parse(RegExp(r'(\d+) shown').firstMatch(lines.last)![1]!);
    expect(shown, lines.where((l) => l.startsWith('- ')).length);
    expect(shown, lessThan(40));
  });

  test('CLI explore and MCP explore', () async {
    final out = await cli([
      'explore',
      temp.path,
      'retries',
      '--depth',
      '2',
      '--budget',
      '600',
    ]);
    expect(out.exitCode, 0, reason: '${out.stderr}');
    expect(out.stdout, contains('\nlib/sync.dart#retries  declaration'));
    final call = await cli([
      'call',
      temp.path,
      'explore',
      jsonEncode({'what': 'Blueprint'}),
    ]);
    expect(call.exitCode, 0, reason: '${call.stderr}');
    expect(call.stdout, contains('design  note'));
    final bad = await cli([
      'call',
      temp.path,
      'explore',
      jsonEncode({'what': 'x', 'budget': 5}),
    ]);
    expect(bad.exitCode, 1);
    final badDepth = await cli([
      'call',
      temp.path,
      'explore',
      '{"what":"x","depth":1.5}',
    ]);
    expect(badDepth.exitCode, 1);
  });

  group('to and near', () {
    Future<String> way(String from, String to) =>
        exploreGraph(storage, what: from, to: to);

    test('the way between two pages, and from a page into the code', () async {
      expect((await way('Work log', 'Design doc')).split('\n'), [
        'From log to design, 2 steps:',
        startsWith('- log  Work log'),
        '  links to',
        startsWith('- sync-notes  Sync notes'),
        '  links to',
        startsWith('- design  Design doc'),
      ]);
      expect(
        await way('helper', 'sync.dart'),
        startsWith('Where it starts is not clear. Several nodes match'),
      );
      expect(await way('sync.dart', 'util.dart'), contains('\n  imports\n'));
    });

    test('no way, the same page, a name that is not there', () async {
      expect(await way('retry-a', 'design'), 'No way from retry-a to design');
      expect(await way('hub', 'hub'), 'hub: both are the same');
      expect(
        await way('design', 'qqqqqq'),
        startsWith('Where it ends is not clear. '),
      );
    });

    test('what is close but not linked', () async {
      final out = await exploreGraph(storage, what: 'log', near: true);
      expect(out.split('\n'), [
        'Close to log, not linked with it:',
        allOf(startsWith('- design  Design doc'), endsWith('sync-notes')),
      ]);
      expect(
        await exploreGraph(storage, what: 'retry-a', near: true),
        'Nothing is close to retry-a without a link',
      );
    });

    test('a page that only a link names is never passed through', () {
      Claim link(String from, String to) => Claim(
        s: from,
        r: 'links_to',
        o: to,
        src: ClaimSource(id: from),
        by: 'human',
        sure: 'extracted',
        at: '2026-12-21',
      );
      NoteRef note(String id) => NoteRef(
        id: id,
        path: 'notes/$id.typ',
        title: id,
        kind: 'note',
        outgoingLinks: const [],
      );
      final data = ExploreData(
        index: VaultIndex(
          notesByPath: {
            for (final id in ['open-a', 'open-b']) 'notes/$id.typ': note(id),
          },
          backlinksByTarget: const {},
          tasks: const [],
        ),
        indexDate: null,
        claims: [link('open-a', 'closed'), link('open-b', 'closed')],
        maps: const {},
        mapDates: const {},
        facts: const [],
        decisions: const [],
      );
      expect(
        wayText(data, from: 'open-a', to: 'open-b'),
        'No way from open-a to open-b',
      );
      expect(
        closeText(data, what: 'open-a'),
        'Nothing is close to open-a without a link',
      );
    });

    test('the command line and MCP take both, but not together', () async {
      final to = await cli(['explore', temp.path, 'log', '--to', 'design']);
      expect(to.stdout, startsWith('From log to design, 2 steps:'));
      final near = await cli(['explore', temp.path, 'log', '--near']);
      expect(near.stdout, startsWith('Close to log'));
      final call = await cli([
        'call', temp.path, 'explore', '{"what":"log","to":"design"}', //
      ]);
      expect(call.stdout, contains('From log to design, 2 steps:'));
      for (final bad in const [
        '{"what":"log","to":"design","near":true}',
        '{"what":"log","near":true,"format":"mermaid"}',
      ]) {
        final out = await cli(['call', temp.path, 'explore', bad]);
        expect(out.exitCode, 1, reason: bad);
      }
      final both = await cli([
        'explore', temp.path, 'log', '--near', '--to', 'design', //
      ]);
      expect(both.exitCode, isNot(0));
    });
  });

  test(
    'the MCP server keeps the data and reloads when a claim file changes',
    () async {
      final process = await Process.start(Platform.resolvedExecutable, [
        cliFile,
        'mcp',
        temp.path,
      ]);
      final lines = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      );
      var id = 0;
      Future<String> tool(Map<String, Object> args) async {
        process.stdin.writeln(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': ++id,
            'method': 'tools/call',
            'params': {'name': 'explore', 'arguments': args},
          }),
        );
        expect(await lines.moveNext(), true);
        return ((jsonDecode(lines.current)
                as Map)['result']['content'][0]['text'])
            as String;
      }

      expect(await tool({'what': 'retry-a'}), isNot(contains('links to')));
      expect(await tool({'what': 'retry-a'}), isNot(contains('links to')));
      final path = claimFilePath('retry-a');
      await writeClaimFile(storage, path, [
        const Claim(
          s: 'retry-a',
          r: 'links_to',
          o: 'retry-b',
          src: ClaimSource(id: 'retry-a'),
          by: 'parser:test@1',
          sure: 'extracted',
          at: '2026-12-21',
        ),
      ]);
      expect(await tool({'what': 'retry-a'}), contains('links to\n- retry-b'));
      await storage.delete(path);
      expect(await tool({'what': 'retry-a'}), isNot(contains('links to')));
      await process.stdin.close();
      expect(await process.exitCode, 0);
      await lines.cancel();
    },
  );
}
