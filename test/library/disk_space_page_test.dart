import 'dart:async';
import 'dart:io';

import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/disk_space_page.dart';
import 'package:anthorum_ui/widgets/size_tree_view.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../support/disk_report.dart';

class _NoFolders extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  @override
  Future<String?> getApplicationSupportPath() async => null;
}

Finder box(String path) => find.byKey(ValueKey('size-box-$path'));

Future<void> pumpPage(
  WidgetTester tester, {
  DiskReader? read,
  Size size = const Size(360, 1600),
  double text = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: anthorumTheme(Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(text)),
        child: child!,
      ),
      home: DiskSpacePage(
        storage: LocalVaultStorage(Directory.systemTemp),
        read: read ?? (_, _, _) async => demoDiskReport(),
        canPick: false,
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

void main() {
  test('the disk of a folder that Android shares', () {
    const tree = 'content://com.android.externalstorage.documents/tree/';
    expect(
      diskOfTree('${tree}primary%3ADocuments%2FVault'),
      '/storage/emulated/0',
    );
    expect(diskOfTree('${tree}1A2B-3C4D%3AVault'), '/storage/1A2B-3C4D');
    expect(diskOfTree('content://com.example.cloud/tree/12%3Aa'), isNull);
  });

  testWidgets('the vault the app opens is measured as its folder', (
    tester,
  ) async {
    final vault = Directory.systemTemp.createTempSync('disk-vault-');
    addTearDown(() => vault.deleteSync(recursive: true));
    File('${vault.path}/a.typ').writeAsStringSync('words');
    await tester.runAsync(() async {
      // The app never hands over the folder itself, always this around it.
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(Brightness.light),
          home: DiskSpacePage(
            storage: CompositeVaultStorage(LocalVaultStorage(vault), {}),
          ),
        ),
      );
      final summary = find.byKey(const Key('disk-space-summary'));
      for (var i = 0; i < 100 && summary.evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
      expect(
        tester.widget<Text>(summary).data,
        allOf(contains('1 file'), contains(' free of ')),
      );
    });
  }, skip: Platform.isWindows); // no `df` there
  testWidgets('a folder opens and folds in place', (tester) async {
    await pumpPage(tester);
    expect(box('app'), findsOneWidget);
    expect(box('app/build'), findsNothing);
    final before = tester.getTopLeft(box('app'));
    await tester.tap(box('app'));
    await tester.pumpAndSettle();
    expect(box('app/build'), findsOneWidget);
    expect((tester.getTopLeft(box('app')) - before).distance, lessThan(1));
    expect(find.byKey(const Key('size-tree-selected')), findsOneWidget);
    await tester.tap(box('app'));
    await tester.pumpAndSettle();
    expect(box('app/build'), findsNothing);
  });

  testWidgets('chips narrow the list and a row shows its place', (
    tester,
  ) async {
    await pumpPage(tester);
    final apk = find.byKey(const ValueKey('size-flagged-app/build'));
    final cache = find.byKey(const ValueKey('size-flagged-bot/__pycache__'));
    expect(apk, findsOneWidget);
    final chip = find.byKey(const ValueKey('size-flag-cache'));
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(apk, findsNothing);
    await tester.tap(cache);
    await tester.pumpAndSettle();
    expect(box('bot/__pycache__'), findsOneWidget);
    final centre = tester.getCenter(box('bot/__pycache__'));
    expect(centre.dx, inInclusiveRange(16, 344));
  });

  testWidgets('the graph shows the same with sizes and flags', (tester) async {
    await pumpPage(tester);
    await tester.tap(find.byTooltip('Graph'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('size-graph')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fits a narrow phone with large text', (tester) async {
    await pumpPage(tester, text: 1.5);
    await tester.tap(box('app'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('says what it does while it reads, and when it fails', (
    tester,
  ) async {
    final answer = Completer<DiskReport>();
    late void Function(int) progress;
    await pumpPage(
      tester,
      read: (_, onProgress, _) {
        progress = onProgress;
        return answer.future;
      },
    );
    progress(4000);
    await tester.pump();
    expect(find.text('Measuring… 4000 files so far'), findsOneWidget);
    answer.completeError(const FileSystemException('gone'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Could not read this folder'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets("says when the app's own folder cannot be found", (tester) async {
    final paths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _NoFolders();
    addTearDown(() => PathProviderPlatform.instance = paths);
    await pumpPage(tester);
    await tester.tap(find.byKey(const Key('disk-space-folder')));
    await tester.pumpAndSettle();
    await tester.tap(find.text("The app's own files"));
    await tester.pumpAndSettle();
    expect(find.text('Could not read this folder'), findsOneWidget);
  });

  testWidgets('leaving stops the reading', (tester) async {
    var stopped = false;
    await pumpPage(
      tester,
      read: (_, _, stop) {
        unawaited(stop.then((_) => stopped = true));
        return Completer<DiskReport>().future;
      },
    );
    await tester.pumpWidget(const SizedBox());
    expect(stopped, isTrue);
  });

  testWidgets('reads a real folder beside the UI', (tester) async {
    final dir = Directory.systemTemp.createTempSync('disk_page');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/a/Cargo.toml').createSync(recursive: true);
    File('${dir.path}/a/target/x')
      ..createSync(recursive: true)
      ..writeAsBytesSync(List.filled(5000, 1));
    // Isolates and processes answer in real time only.
    await tester.runAsync(
      () => tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(Brightness.light),
          home: DiskSpacePage(storage: LocalVaultStorage(dir)),
        ),
      ),
    );
    for (var i = 0; i < 100 && find.text('5 KB').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    expect(find.text('5 KB highlighted'), findsWidgets);
  });

  test('a tree of 20,000 nodes only costs what is open', () {
    final state = SizeTreeState(
      SizeTree(
        'big',
        'lines',
        SizeNode(
          'big',
          'folder',
          20100,
          children: [
            for (var i = 0; i < 100; i++)
              SizeNode(
                'd$i',
                'folder',
                201,
                children: [
                  for (var j = 0; j < 200; j++)
                    SizeNode('f$j', 'code', 1, flag: j == 7 ? 'unused' : null),
                ],
              ),
          ],
        ),
      ),
    );
    expect(state.rows(), hasLength(14)); // the root, 12 folders, "88 more"
    expect(state.flaggedIn(state.tree.root), 100);
    final id = state.reveal('d99/f7');
    expect(state.rows().map((r) => r.id), contains(id));
    expect(sizeAmount(20100, 'lines'), '20,100 lines');
    expect(sizeAmount(1, 'lines'), '1 line');
    expect(sizeFlagLabel('anything else'), 'anything else');
  });

  test('two pieces of code with one name are two boxes', () {
    final state = SizeTreeState(
      const SizeTree(
        't',
        'lines',
        SizeNode(
          't',
          'file',
          5,
          children: [
            SizeNode('get', 'code', 3),
            SizeNode('get', 'code', 2, flag: 'unused'),
          ],
        ),
      ),
    );
    expect(state.rows().map((r) => r.id).toSet(), hasLength(3));
  });
}
