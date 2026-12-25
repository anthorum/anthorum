import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/settings/learned_page.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        EnrichFeedback,
        HealEdit,
        HealRecord,
        LocalVaultStorage,
        NoteRef,
        VaultIndex,
        appendHealRecords,
        enrichFeedbackDir,
        enrichRemoved,
        loadEnrichLessons,
        loadHealLedger,
        passageSha,
        readFactDecisions,
        readFactRecords,
        recordFactDecision;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart' show ByteData, FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/temp_dir.dart';
import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// "What Anthorum learned" (SL.10) against its frames, with made-up names.
/// `RENDER_DIR=<folder>` also saves a picture of each.
Map<String, Object?> _spec(String frame, Brightness brightness) =>
    (jsonDecode(
              File(
                'design/figcraft/specs/${frame}_${brightness.name}.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, Object?>();

final _renderDir = Platform.environment['RENDER_DIR'];
final _shot = GlobalKey();

/// Days of this December, so the rows never need a year.
String _at(int day) =>
    DateTime(DateTime.now().year, 12, day, 12).toUtc().toIso8601String();

NoteRef _page(String id, String title, String kind, {String? path}) => NoteRef(
  id: id,
  path: path ?? 'notes/$id.typ',
  title: title,
  kind: kind,
  outgoingLinks: const [],
);

Future<WorkspaceController> _vault({bool empty = false}) async {
  final root = await Directory.systemTemp.createTemp('learned-frame');
  addTearDown(() => deleteTempDir(root));
  final storage = LocalVaultStorage(root);
  if (!empty) {
    EnrichFeedback row(
      String surface,
      String entity,
      int day, {
      bool accepted = true,
      String by = 'llm',
      String? signal,
    }) => EnrichFeedback(
      surface: surface,
      entity: entity,
      accepted: accepted,
      signal: signal,
      note: 'daily/a.typ',
      at: _at(day),
      proposedBy: by,
    );
    await storage.createDirectory(enrichFeedbackDir);
    await storage.writeText(
      '$enrichFeedbackDir/mac-1.jsonl',
      [
        for (final day in [2, 5, 9, 20]) row('Kit', 'katherine', day),
        row('the shed', 'workshop', 11, by: 'auto'),
        row('the shed', 'workshop', 18, by: 'auto'),
        row('Rose', 'rose', 19, accepted: false),
        row('travel', 'tag:travel', 17, accepted: false),
        row('Max', 'max', 12),
        row('Max', 'max', 16, accepted: false, signal: enrichRemoved),
      ].map((row) => '${jsonEncode(row)}\n').join(),
    );
    await storage.createDirectory('notes/records/fact');
    await storage.writeText('notes/records/fact/metres.typ', '''
#import "/_system/anthorum.typ" as anthorum
#show: anthorum.note.with(
  id: "metres",
  title: "The garden plan is kept in metres",
  kind: "fact",
  properties: (
    statement: "The garden plan is kept in metres",
    valid_from: "${DateTime.now().year}-12-10",
    cites: ("note:plan",),
  ),
)
''');
    await recordFactDecision(
      storage,
      (await readFactRecords(storage)).single,
      'accepted',
    );
    await storage.writeText('notes/plan.typ', '= Beds\nTwo rows.');
    await appendHealRecords(storage, 'mac-1', [
      HealRecord.proposed(
        detector: 'markdown-heading',
        tier: 1,
        at: _at(20),
        device: 'mac-1',
        subject: 'notes/plan.typ',
        edits: const [
          HealEdit(
            path: 'notes/plan.typ',
            start: 0,
            before: '# Beds',
            after: '= Beds',
          ),
        ],
      ).copyWith(status: 'applied'),
    ]);
  }
  final workspace = WorkspaceController(
    taskScheduler: TaskScheduler(),
    reconcileTasks: (_) async {},
  );
  addTearDown(workspace.dispose);
  return workspace
    ..vault = Vault.withStorage(storage)
    ..deviceId = 'phone-1'
    ..index = VaultIndex(
      notesByPath: {
        for (final page in [
          _page('katherine', 'Katherine Sample', 'person'),
          _page('rose', 'Rose Example', 'person'),
          _page('max', 'Max Example', 'person'),
          _page('workshop', 'Garden workshop', 'place'),
          _page('plan', 'Garden plan', 'note'),
        ])
          page.path: page,
      },
      backlinksByTarget: const {},
    );
}

/// Runs real file work until [done], however slow the machine, then lets the
/// animations end.
Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 2000 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 4)),
    );
    await tester.pump(const Duration(milliseconds: 1));
  }
  expect(done(), isTrue, reason: 'the page never got there');
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

bool _sees(String text) => find.textContaining(text).evaluate().isNotEmpty;

Future<void> _show(
  WidgetTester tester,
  WorkspaceController workspace, {
  Brightness brightness = Brightness.light,
  ValueChanged<String>? onOpenPath,
}) async {
  // The test font is wider than Roboto, so its rows take more lines.
  tester.view.physicalSize = Size(360, _renderDir == null ? 1600 : 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _shot,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: anthorumTheme(brightness),
        home: LearnedPage(workspace: workspace, onOpenPath: onOpenPath),
      ),
    ),
  );
  await _until(tester, () => !_sees('Reading'));
}

Future<void> _save(WidgetTester tester, String name) async {
  final dir = _renderDir;
  if (dir == null) return;
  await tester.runAsync(() async {
    final boundary =
        _shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(dir).createSync(recursive: true);
    File('$dir/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
  });
}

Finder _button(String row, String label) => find.descendant(
  of: find.ancestor(of: find.text(row), matching: find.byType(ListTile)),
  matching: find.text(label),
);

void main() {
  setUpAll(() async {
    if (_renderDir == null) return;
    final fonts =
        '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts';
    Future<ByteData> bytes(String name) async =>
        ByteData.sublistView(File('$fonts/$name').readAsBytesSync());
    await (FontLoader('Roboto')
          ..addFont(bytes('Roboto-Regular.ttf'))
          ..addFont(bytes('Roboto-Medium.ttf')))
        .load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(bytes('MaterialIcons-Regular.otf'))).load();
  });

  void expectFrame(WidgetTester tester, String frame, Brightness brightness) {
    final result = compareScreen(
      tester,
      frameDigest(_spec(frame, brightness)),
      brightness: brightness,
    );
    expect(result.ok, isTrue, reason: result.toString());
  }

  for (final brightness in Brightness.values) {
    testWidgets('settings_learned ${brightness.name} frame', (tester) async {
      final workspace = (await tester.runAsync(_vault))!;
      await _show(tester, workspace, brightness: brightness);
      await _save(tester, 'settings_learned_${brightness.name}');
      expectFrame(tester, 'settings_learned', brightness);
    });

    testWidgets('settings_learned_forgotten ${brightness.name} frame', (
      tester,
    ) async {
      final workspace = (await tester.runAsync(_vault))!;
      await _show(tester, workspace, brightness: brightness);
      await tester.tap(_button('“Kit” is Katherine Sample', 'Forget'));
      await _until(tester, () => _sees('Forgotten'));
      await _save(tester, 'settings_learned_forgotten_${brightness.name}');
      expectFrame(tester, 'settings_learned_forgotten', brightness);
    });
  }

  testWidgets('a forgotten name is written down, and Undo brings it back', (
    tester,
  ) async {
    final workspace = (await tester.runAsync(_vault))!;
    final storage = workspace.vault!.storage;
    Future<int> kit() async => (await tester.runAsync(
      () => loadEnrichLessons(storage),
    ))!.where((r) => r.surface == 'Kit').length;
    await _show(tester, workspace);
    final before = workspace.indexRevision;
    await tester.tap(_button('“Kit” is Katherine Sample', 'Forget'));
    await _until(tester, () => _sees('Forgotten'));
    expect(find.text('“Kit” is Katherine Sample'), findsNothing);
    expect(await kit(), 0);
    // Suggestions already worked out are worked out again.
    expect(workspace.indexRevision, greaterThan(before));
    await tester.tap(find.text('Undo').last);
    await _until(tester, () => _sees('“Kit” is Katherine Sample'));
    expect(find.text('“Kit” is Katherine Sample'), findsOneWidget);
    expect(await kit(), 4);
  });

  testWidgets('a decision is forgotten and a repair undone', (tester) async {
    final workspace = (await tester.runAsync(_vault))!;
    final storage = workspace.vault!.storage;
    await _show(tester, workspace);
    await tester.tap(_button('The garden plan is kept in metres', 'Forget'));
    await _until(tester, () => _sees('Forgotten'));
    final decisions = await tester.runAsync(() => readFactDecisions(storage));
    expect(decisions!.last.decision, 'retracted');

    await tester.tap(_button('Fix heading in Garden plan', 'Undo'));
    await _until(tester, () => _sees('Repair undone'));
    expect(find.text('Fix heading in Garden plan'), findsNothing);
    expect(
      await tester.runAsync(() => storage.readText('notes/plan.typ')),
      startsWith('# Beds'),
    );
    final ledger = await tester.runAsync(() => loadHealLedger(storage));
    expect(ledger!.latest.values.single.status, 'reverted');
  });

  testWidgets('a decision held back from agents says so', (tester) async {
    final workspace = (await tester.runAsync(_vault))!;
    final storage = workspace.vault!.storage;
    await tester.runAsync(() async {
      const path = 'notes/records/fact/metres.typ';
      final record = await storage.readText(path);
      await storage.writeText(
        path,
        record.replaceFirst(
          'cites: ("note:plan",),',
          'cites: ("note:plan",),\n'
              '    cite_shas: ("${passageSha('Three rows.')}",),',
        ),
      );
      await recordFactDecision(
        storage,
        (await readFactRecords(storage)).single,
        'accepted',
      );
    });
    await _show(tester, workspace);
    expect(find.textContaining('Held back from agents'), findsOneWidget);
    expect(find.textContaining('Agents use it'), findsNothing);
  });

  testWidgets('a repair stays when its page changed since', (tester) async {
    final workspace = (await tester.runAsync(_vault))!;
    await tester.runAsync(
      () => workspace.vault!.storage.writeText('notes/plan.typ', 'New text'),
    );
    await _show(tester, workspace);
    await tester.tap(_button('Fix heading in Garden plan', 'Undo'));
    await _until(tester, () => _sees('The page changed since'));
    expect(find.text('Fix heading in Garden plan'), findsOneWidget);
    expect(find.textContaining('The page changed since'), findsOneWidget);
  });

  testWidgets('filter by word and by group, and open the page', (tester) async {
    final workspace = (await tester.runAsync(_vault))!;
    String? opened;
    await _show(tester, workspace, onOpenPath: (path) => opened = path);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Said no'));
    await tester.pump();
    expect(find.text('“Kit” is Katherine Sample'), findsNothing);
    expect(find.text('“Rose” is not Rose Example'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
    await tester.enterText(find.byType(TextField), 'shed');
    await tester.pump();
    expect(find.text('“Rose” is not Rose Example'), findsNothing);
    await tester.tap(find.text('“the shed” is Garden workshop'));
    expect(opened, 'notes/workshop.typ');
    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pump();
    expect(find.text('No match'), findsOneWidget);
  });

  testWidgets('an empty vault says what fills the page', (tester) async {
    final workspace = (await tester.runAsync(() => _vault(empty: true)))!;
    await _show(tester, workspace);
    expect(find.text('Nothing learned yet'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });
}
