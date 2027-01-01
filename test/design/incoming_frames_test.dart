import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:anthorum/settled_pages.dart';
import 'package:anthorum/sync_versions.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/processing_jobs.dart';
import 'package:anthorum/widgets/incoming/did_by_itself.dart';
import 'package:anthorum/widgets/incoming/incoming_screen.dart';
import 'package:anthorum/widgets/incoming/learned_list.dart';
import 'package:anthorum/widgets/incoming/processing_list.dart';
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
        loadEnrichLessons,
        loadHealLedger,
        passageSha,
        readFactDecisions,
        readFactRecords,
        recordFactDecision;
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart' show ByteData, FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/temp_dir.dart';
import 'support/frame_digest.dart';
import 'support/frame_spec.dart';
import 'support/screen_compare.dart';

final _renderDir = Platform.environment['RENDER_DIR'];
final _shot = GlobalKey();

/// The last December that is over: this year's would lie ahead until it comes.
final _year = DateTime.now().year - 1;

String _at(int day) => DateTime(_year, 12, day, 12).toUtc().toIso8601String();

NoteRef _page(String id, String title, String kind, {String? path}) => NoteRef(
  id: id,
  path: path ?? 'notes/$id.typ',
  title: title,
  kind: kind,
  outgoingLinks: const [],
);

Future<WorkspaceController> _vault({
  bool empty = false,
  bool job = false,
  bool settled = false,
}) async {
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
    }) => EnrichFeedback(
      surface: surface,
      entity: entity,
      accepted: accepted,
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
        row('Max', 'max', 16, accepted: false),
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
    valid_from: "$_year-12-10",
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
  if (job) {
    await storage.createDirectory('_system/jobs/articles');
    await storage.writeText(
      '_system/jobs/articles/a.json',
      jsonEncode({'title': 'Heat pump manual', 'status': 'processing'}),
    );
  }
  if (settled) {
    final now = utf8.encode(await storage.readText('notes/plan.typ'));
    await addSettledPage(
      storage,
      SettledPage(
        path: 'notes/plan.typ',
        at: DateTime.parse(_at(21)),
        copyPath: await keepSyncVersion(
          storage,
          'notes/plan.typ',
          utf8.encode('= Beds\nOne row.'),
        ),
        keptSha256: sha256.convert(now).toString(),
        keptHere: false,
        peerId: 'pixel',
      ),
    );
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

String _device(String? peerId) => peerId == 'pixel' ? 'Pixel 8' : 'Nextcloud';

bool _sees(String text) => find.textContaining(text).evaluate().isNotEmpty;

/// The parts "Did by itself" and "Remembers" as Incoming shows them.
class _Incoming extends StatefulWidget {
  const _Incoming(this.workspace, this.start, this.onOpenPath, this.did);
  final WorkspaceController workspace;
  final IncomingPart start;
  final ValueChanged<String>? onOpenPath;
  final List<DidByItself> did;

  @override
  State<_Incoming> createState() => _IncomingState();
}

class _IncomingState extends State<_Incoming> {
  late final _learned = Learned(widget.workspace, did: widget.did);
  final _jobs = ProcessingJobs();
  final _waiting = ValueNotifier(0);

  @override
  void initState() {
    super.initState();
    _jobs.refresh(widget.workspace.vault!.storage);
  }

  @override
  void dispose() {
    _learned.dispose();
    _jobs.dispose();
    _waiting.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IncomingScreen(
    start: widget.start,
    waiting: _waiting,
    actions: (_, part) => [
      if (part == IncomingPart.did)
        IconButton(onPressed: () {}, icon: const Icon(Icons.refresh)),
    ],
    part: (_, part) => switch (part) {
      IncomingPart.asks => const SliverToBoxAdapter(child: SizedBox.shrink()),
      IncomingPart.did => DidPart(
        workspace: widget.workspace,
        learned: _learned,
        jobs: _jobs,
        job: (job) => ProcessingJobCard(
          job: job,
          jobs: _jobs,
          onQueued: (_) {},
          titleForPath: (_) => null,
        ),
        onOpenPath: widget.onOpenPath,
      ),
      IncomingPart.remembers => RemembersPart(
        learned: _learned,
        onOpenPath: widget.onOpenPath,
      ),
    },
  );
}

Future<void> _show(
  WidgetTester tester,
  WorkspaceController workspace, {
  Brightness brightness = Brightness.light,
  ValueChanged<String>? onOpenPath,
  IncomingPart part = IncomingPart.remembers,
  List<DidByItself> did = const [],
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
        home: _Incoming(workspace, part, onOpenPath, did),
      ),
    ),
  );
  await _until(
    tester,
    () => part == IncomingPart.remembers
        ? !_sees('Reading')
        : (_sees('On') || _sees('Off')) &&
              (_sees('Recently auto-fixed') || _sees('changed nothing')),
  );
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
    // The frame is drawn in its own December, so it shows no year.
    final spec = jsonEncode(
      frameSpec(frame, brightness),
    ).replaceAll(RegExp(r'(?<=\d Dec)\b'), ' $_year');
    final result = compareScreen(
      tester,
      frameDigest((jsonDecode(spec) as Map).cast<String, Object?>()),
      brightness: brightness,
    );
    expect(result.ok, isTrue, reason: result.toString());
  }

  for (final brightness in Brightness.values) {
    testWidgets('incoming_remembers ${brightness.name} frame', (tester) async {
      final workspace = (await tester.runAsync(_vault))!;
      await _show(tester, workspace, brightness: brightness);
      await _save(tester, 'incoming_remembers_${brightness.name}');
      expectFrame(tester, 'incoming_remembers', brightness);
    });

    testWidgets('incoming_did ${brightness.name} frame', (tester) async {
      final workspace = (await tester.runAsync(
        () => _vault(job: true, settled: true),
      ))!;
      await _show(
        tester,
        workspace,
        brightness: brightness,
        part: IncomingPart.did,
        did: didByItself(
          workspace,
          _device,
          (_, _) async => true,
          (_, _) async => true,
        ),
      );
      await _until(tester, () => _sees('Heat pump manual'));
      await _save(tester, 'incoming_did_${brightness.name}');
      expectFrame(tester, 'incoming_did', brightness);
    });

    testWidgets('incoming_forgotten ${brightness.name} frame', (tester) async {
      final workspace = (await tester.runAsync(_vault))!;
      await _show(tester, workspace, brightness: brightness);
      await tester.tap(_button('“Kit” is Katherine Sample', 'Forget'));
      await _until(tester, () => _sees('Forgotten'));
      await _save(tester, 'incoming_forgotten_${brightness.name}');
      expectFrame(tester, 'incoming_forgotten', brightness);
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

    await tester.tap(find.text('Did by itself'));
    await _until(tester, () => _sees('Make it a heading in Garden plan'));
    expect(find.textContaining('Markdown heading · Fixed by'), findsOneWidget);
    expect(find.textContaining('# Beds -> = Beds'), findsOneWidget);
    await tester.tap(_button('Make it a heading in Garden plan', 'Undo'));
    await _until(tester, () => _sees('Repair undone'));
    expect(find.text('Make it a heading in Garden plan'), findsNothing);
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
    await _show(tester, workspace, part: IncomingPart.did);
    await tester.tap(_button('Make it a heading in Garden plan', 'Undo'));
    await _until(tester, () => _sees('The page changed since'));
    expect(find.text('Make it a heading in Garden plan'), findsOneWidget);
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

  testWidgets('a repair said yes to is not called automatic', (tester) async {
    final workspace = (await tester.runAsync(_vault))!;
    await tester.runAsync(
      () => appendHealRecords(workspace.vault!.storage, 'mac-1', [
        HealRecord.proposed(
          detector: 'same-name',
          tier: 2,
          at: _at(21),
          device: 'mac-1',
          subject: 'notes/plan.typ',
          edits: const [
            HealEdit(
              path: 'notes/plan.typ',
              start: 8,
              before: 'Two',
              after: '2',
            ),
          ],
        ).copyWith(status: 'accepted'),
      ]),
    );
    await _show(tester, workspace, part: IncomingPart.did);
    expect(find.text('Recently auto-fixed · 1'), findsOneWidget);
    expect(find.text('Repairs · 1'), findsOneWidget);
    expect(find.textContaining('You said yes'), findsOneWidget);
    expect(find.text('Undo'), findsNWidgets(2));
  });

  testWidgets('Undo puts the copy back that sync did not take, once', (
    tester,
  ) async {
    final workspace = (await tester.runAsync(() => _vault(settled: true)))!;
    final storage = workspace.vault!.storage;
    final did = didByItself(
      workspace,
      _device,
      (_, _) async => true,
      (_, _) async => true,
    );
    await _show(tester, workspace, part: IncomingPart.did, did: did);
    expect(find.textContaining('Took the copy from Pixel 8'), findsOneWidget);
    await tester.tap(_button('Garden plan', 'Undo'));
    await _until(tester, () => _sees('The other copy is back'));
    expect(
      await tester.runAsync(() => storage.readText('notes/plan.typ')),
      contains('One row.'),
    );
    expect(await tester.runAsync(did.first), isEmpty);
    // The Sync page still knows why the copy is there.
    final pages = await tester.runAsync(() => listSettledPages(storage));
    expect(pages!.single.undone, isTrue);
  });

  testWidgets('a page typed on after sync chose stays as it is', (
    tester,
  ) async {
    final workspace = (await tester.runAsync(() => _vault(settled: true)))!;
    final storage = workspace.vault!.storage;
    await tester.runAsync(
      () => storage.writeText('notes/plan.typ', 'New text'),
    );
    final did = didByItself(
      workspace,
      _device,
      (_, _) async => true,
      (_, _) async => true,
    );
    await _show(tester, workspace, part: IncomingPart.did, did: did);
    await tester.tap(_button('Garden plan', 'Undo'));
    await _until(tester, () => _sees('The page changed since'));
    expect(find.text('Garden plan'), findsOneWidget);
    expect(
      await tester.runAsync(() => storage.readText('notes/plan.typ')),
      'New text',
    );
  });

  testWidgets('another part of the app adds its rows with Undo', (
    tester,
  ) async {
    final workspace = (await tester.runAsync(() => _vault(empty: true)))!;
    var undone = 0;
    await _show(
      tester,
      workspace,
      part: IncomingPart.did,
      did: [
        () async => [
          LearnedRow(
            LearnedGroup.fixed,
            'sync-1',
            icon: Icons.sync,
            title: 'Took the newer copy of Garden plan',
            subtitle: 'From the computer',
            takeBack: () async {
              undone++;
              return null;
            },
          ),
        ],
      ],
    );
    await tester.tap(_button('Took the newer copy of Garden plan', 'Undo'));
    await tester.pumpAndSettle();
    expect(undone, 1);
    expect(find.text('Anthorum changed nothing by itself'), findsOneWidget);
  });

  testWidgets('nothing done says so, and the switch is still there', (
    tester,
  ) async {
    final workspace = (await tester.runAsync(() => _vault(empty: true)))!;
    await _show(tester, workspace, part: IncomingPart.did);
    expect(find.text('Anthorum changed nothing by itself'), findsOneWidget);
    await tester.tap(find.text('Repair pages automatically'));
    await _until(tester, () => _sees('Only sure fixes'));
    expect(find.text('Repairs'), findsOneWidget);
  });
}
