import 'dart:async';
import 'dart:convert';
import 'dart:io';
// ignore_for_file: depend_on_referenced_packages

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/article_jobs.dart';
import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/main.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/work_surface.dart';
import 'package:typst_flutter/typst_flutter.dart';
import '../support/memory_vault.dart';
import '../support/notifications.dart';
import '../support/settle.dart';
import '../support/temp_dir.dart';
import 'support/home.dart';

void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();

  testWidgets('inserted images reach the preview compiler file map', (
    tester,
  ) async {
    final storage = DelayedStorage();
    await storage.writeBytes('assets/pic.png', [1, 2, 3]);
    final vault = Vault.withStorage(storage);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    controller.vault = vault;
    controller.replaceNote('notes/current.typ', '');
    home.sourceController.text = '';
    await tester.pump();
    final editor = tester.widget<AnthorumRichEditor>(
      find.byType(AnthorumRichEditor),
    );
    editor.controller.loadSource('');
    editor.controller.applyMagic(
      const MagicRequest(
        action: MagicAction.attachment,
        value: '/assets/pic.png',
        kind: 'image',
      ),
    );
    await tester.pump();
    home.mode = 'preview';
    controller.notifyListeners();
    await tester.pump();
    var viewer = tester.widget<TypstDocumentViewer>(
      find.byType(TypstDocumentViewer),
    );
    expect(viewer.files!['assets/pic.png'], [1, 2, 3]);

    home.mode = 'source';
    controller.notifyListeners();
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'No image reference');
    await tester.pump();
    home.mode = 'preview';
    controller.notifyListeners();
    await tester.pump();
    viewer = tester.widget<TypstDocumentViewer>(
      find.byType(TypstDocumentViewer),
    );
    expect(viewer.files!.containsKey('assets/pic.png'), isFalse);
  });

  testWidgets('old note assets cannot repopulate a newer note preview', (
    tester,
  ) async {
    final storage = DelayedStorage();
    await storage.writeText('notes/a.typ', '#image("/assets/old.png")');
    await storage.writeText('notes/b.typ', 'New note');
    await storage.writeBytes('assets/old.png', [4, 5, 6]);
    final vault = Vault.withStorage(storage);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    controller.vault = vault;
    controller.replaceNote('notes/current.typ', 'Current note');
    home.mode = 'library';
    controller.notifyListeners();
    await tester.pump();
    final releaseAsset = Completer<void>();
    storage.readGate = releaseAsset.future;
    storage.gatedPath = 'assets/old.png';
    final page = tester.widget<LibraryView>(find.byType(LibraryView));
    page.onOpenPath('notes/a.typ');
    await tester.pump();
    page.onOpenPath('notes/b.typ');
    await tester.pump();
    home.mode = 'preview';
    controller.notifyListeners();
    await tester.pump();
    var viewer = tester.widget<TypstDocumentViewer>(
      find.byType(TypstDocumentViewer),
    );
    expect(viewer.files!.containsKey('assets/old.png'), isFalse);
    releaseAsset.complete();
    await tester.pump();
    viewer = tester.widget<TypstDocumentViewer>(
      find.byType(TypstDocumentViewer),
    );
    expect(viewer.files!.containsKey('assets/old.png'), isFalse);
  });

  testWidgets('share PDF waits for the current asset load', (tester) async {
    final storage = DelayedStorage();
    await storage.writeBytes('assets/pic.png', [1, 2, 3]);
    final vault = Vault.withStorage(storage);
    final releaseAsset = Completer<void>();
    storage.readGate = releaseAsset.future;
    storage.gatedPath = 'assets/pic.png';
    String? compiledSource;
    String? compiledPaper;
    Map<String, Uint8List>? compiledFiles;
    String? sharedName;
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          onCompilePdf:
              ({required source, required files, String paper = 'a4'}) async {
                compiledSource = source;
                compiledPaper = paper;
                compiledFiles = files;
                return Uint8List.fromList([1, 2, 3]);
              },
          onSharePdf: (name, _) async => sharedName = name,
        ),
      ),
    );
    await tester.pump();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.vaultRegistry = VaultRegistry(
      File('/unused/vaults.json'),
      [],
      '',
      pdfPaper: 'us-letter',
    );
    final controller = home.workspace;
    const source = '#image("/assets/pic.png")';
    controller.vault = vault;
    controller.replaceNote('notes/current.typ', source);
    home.sourceController.text = source;
    controller.notifyListeners();
    await tester.pump();
    storage.readGate = releaseAsset.future;
    storage.gatedPath = 'assets/pic.png';

    unawaited(home.sharePdfForTesting());
    await tester.pump();
    await tester.pump();
    expect(compiledSource, isNull);
    expect(sharedName, isNull);
    releaseAsset.complete();
    await tester.pump();
    await tester.pump();
    expect(compiledSource, source);
    expect(compiledPaper, 'us-letter');
    expect(compiledFiles!['assets/pic.png'], [1, 2, 3]);
    expect(sharedName, 'current');
  });

  testWidgets('share PDF reports a missing asset without sharing', (
    tester,
  ) async {
    var compileCalls = 0;
    var shareCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          onCompilePdf:
              ({required source, required files, String paper = 'a4'}) async {
                compileCalls++;
                // The compiler's own message; the native engine is not loaded
                // in widget tests, so the real one would report that instead.
                throw Exception(
                  'file not found (searched at /assets/missing.png)',
                );
              },
          onSharePdf: (_, _) async => shareCalls++,
        ),
      ),
    );
    await tester.pump();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    const source = '#image("/assets/missing.png")';
    controller.vault = Vault.withStorage(MemoryVault());
    controller.replaceNote('notes/missing.typ', source);
    home.sourceController.text = source;
    controller.notifyListeners();
    await tester.pump();
    unawaited(home.sharePdfForTesting());
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(compileCalls, 1);
    expect(shareCalls, 0);
    expect(find.text('Explain Typst error'), findsOneWidget);
  });

  testWidgets('a picture the vault lacks gets a stand-in for the compiler', (
    tester,
  ) async {
    final storage = DelayedStorage();
    await storage.writeBytes('notes/here.png', [1, 2, 3]);
    await storage.createDirectory('assets/unreadable.png');
    Map<String, Uint8List>? compiledFiles;
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          onCompilePdf:
              ({required source, required files, String paper = 'a4'}) async {
                compiledFiles = files;
                return Uint8List.fromList([1, 2, 3]);
              },
          onSharePdf: (_, _) async {},
        ),
      ),
    );
    await tester.pump();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    const source =
        '#image("/assets/gone.png")\n#image("gone.jpg")\n'
        '#image("here.png")\n#image("/assets/unreadable.png")';
    controller.vault = Vault.withStorage(storage);
    controller.replaceNote('notes/current.typ', source);
    home.sourceController.text = source;
    controller.notifyListeners();
    await tester.pump();

    Future<void> share() async {
      unawaited(home.sharePdfForTesting());
      for (var i = 0; i < 3; i++) {
        await tester.pump();
      }
    }

    await share();
    expect(compiledFiles!['assets/gone.png'], isNotEmpty);
    expect(compiledFiles!['gone.jpg'], isNotEmpty);
    expect(compiledFiles!.containsKey('here.png'), isFalse);
    expect(compiledFiles!.containsKey('assets/unreadable.png'), isFalse);

    // The picture arrives later: the page takes it in place of the stand-in.
    await storage.writeBytes('assets/gone.png', [7, 8, 9]);
    await share();
    expect(compiledFiles!['assets/gone.png'], [7, 8, 9]);
  });

  testWidgets(
    'share PDF says the Typst engine is missing, without Typst help',
    (tester) async {
      var compileCalls = 0;
      var shareCalls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            onCompilePdf:
                ({required source, required files, String paper = 'a4'}) async {
                  compileCalls++;
                  // persona roles 2026-12-16: the P30 build had no engine
                  throw ArgumentError(
                    "Failed to load dynamic library 'libtypst_flutter.so': "
                    'dlopen failed',
                  );
                },
            onSharePdf: (_, _) async => shareCalls++,
          ),
        ),
      );
      await tester.pump();
      final dynamic home = tester.state(find.byType(HomeScreen));
      final controller = home.workspace;
      const source = '#image("/assets/missing.png")';
      controller.vault = Vault.withStorage(MemoryVault());
      controller.replaceNote('notes/missing.typ', source);
      home.sourceController.text = source;
      controller.notifyListeners();
      await tester.pump();
      unawaited(home.sharePdfForTesting());
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(compileCalls, 1);
      expect(shareCalls, 0);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Explain Typst error'), findsNothing);
      expect(find.textContaining('missing its Typst engine'), findsOneWidget);
    },
  );

  testWidgets('share PDF drops a stale export after note switch', (
    tester,
  ) async {
    final compileGate = Completer<void>();
    var shareCalls = 0;
    String? compiledSource;
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          onCompilePdf:
              ({required source, required files, String paper = 'a4'}) async {
                compiledSource = source;
                await compileGate.future;
                return Uint8List.fromList([4, 5, 6]);
              },
          onSharePdf: (_, _) async => shareCalls++,
        ),
      ),
    );
    await tester.pump();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    const sourceA = 'A';
    const sourceB = 'B';
    controller.vault = Vault.withStorage(MemoryVault());
    controller.replaceNote('notes/a.typ', sourceA);
    home.sourceController.text = sourceA;
    controller.notifyListeners();
    await tester.pump();
    unawaited(home.sharePdfForTesting());
    await tester.pump();
    expect(compiledSource, sourceA);
    controller.replaceNote('notes/b.typ', sourceB);
    home.sourceController.text = sourceB;
    controller.notifyListeners();
    compileGate.complete();
    await tester.pump();
    await tester.pump();
    expect(shareCalls, 0);
  });

  for (final choice in ['Save as article', 'Add link to today']) {
    testWidgets('Android share sheet: $choice', (tester) async {
      const channel = MethodChannel('org.anthorum.app/share');
      var pending = true;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        expect(call.method, 'getPendingShare');
        if (!pending) return null;
        pending = false;
        return {'text': 'https://example.org/shared', 'title': 'Shared title'};
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final storage = MemoryVault();
      final vault = Vault.withStorage(storage);
      await tester.runAsync(() => vault.ensureCreated());
      await tester.pumpWidget(
        const MaterialApp(home: HomeScreen(startup: emptyStartup)),
      );
      await tester.pumpAndSettle();
      final dynamic home = tester.state(find.byType(HomeScreen));
      home.workspace.vault = vault;
      // Articles belong to the Research extension (CX.3).
      home.workspace.enabledExtensions.value = {'research'};
      home.workspace.index = VaultIndex(notesByPath: {}, backlinksByTarget: {});
      home.workspace.notifyListeners();
      await tester.pump();
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('shareAvailable'),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(find.text('Save as article'), findsOneWidget);
      expect(find.text('Add link to today'), findsOneWidget);
      await tester.tap(find.text(choice));
      await tester.pumpAndSettle();
      if (choice == 'Save as article') {
        final job = SharedArticle.parse('https://example.org/shared')!;
        final data = jsonDecode(await storage.readText(job.path));
        expect(data['status'], 'queued');
        expect(data['title'], 'Shared title');
        expect(vault.isPendingSyncWrite(job.path), isTrue);
        home.mode = 'library';
        home.workspace.notifyListeners();
        await tester.pumpAndSettle();
        if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
          await tester.tap(find.byKey(const Key('kind-menu')));
        }
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('library-kind-Articles')));
        await tester.pumpAndSettle();
        expect(find.text('Shared title'), findsOneWidget);
        expect(
          find.text('Queued · https://example.org/shared'),
          findsOneWidget,
        );
      } else {
        expect(home.workspace.note, await vault.todayNote(DateTime.now()));
        expect(
          home.richController.text,
          contains('https://example.org/shared'),
        );
        final page = home.richController;
        expect(page.selection.isCollapsed, isTrue);
        expect(
          page.text.substring(0, page.selection.end),
          matches(RegExp(r'\d\d:\d\d (.*\n)?https://example\.org/shared$')),
        );
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a shared file is answered once its copy is there', (
    tester,
  ) async {
    const channel = MethodChannel('org.anthorum.app/share');
    final messenger = tester.binding.defaultBinaryMessenger;
    final file = await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('shared-');
      addTearDown(() => deleteTempDir(dir));
      return File('${dir.path}/list.pdf')..writeAsStringSync('a list');
    });
    final waiting = [
      {'path': file!.path, 'name': 'list.pdf', 'mime': 'application/pdf'},
      {'text': 'the next one'},
    ];
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add([call.method, ?call.arguments].join(' '));
      if (call.method != 'getPendingShare') return null;
      return waiting.isEmpty ? null : waiting.removeAt(0);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final storage = _NoAssets();
    final vault = Vault.withStorage(storage);
    await tester.runAsync(() => vault.ensureCreated());
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = vault;
    home.workspace.index = VaultIndex(notesByPath: {}, backlinksByTarget: {});
    home.workspace.notifyListeners();
    await tester.pump();
    unawaited(
      messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('shareAvailable'),
        ),
        (_) {},
      ),
    );
    final attach = find.text('Attach to today');
    await settleUntil(tester, () => attach.evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    await tester.tap(attach);
    final again = find.text('Try again');
    const frame = Duration(milliseconds: 50);
    await settleUntil(tester, () => again.evaluate().isNotEmpty, pump: frame);
    // The next one is offered, and the phone keeps the file.
    final next = find.text('the next one');
    await settleUntil(tester, () => next.evaluate().isNotEmpty, pump: frame);
    expect(next, findsOneWidget);
    expect(calls, ['getPendingShare', 'keepShare share-0', 'getPendingShare']);
    Navigator.of(tester.element(next)).pop();
    await tester.pump(const Duration(seconds: 1));

    storage.broken = false;
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(again);
    const saved = 'shareSaved share-0';
    await settleUntil(tester, () => calls.contains(saved), pump: frame);
    expect(calls.where((call) => call == saved), hasLength(1));
    expect(storage.files.keys, contains('assets/list.pdf'));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a shared recording that was not saved is kept too', (
    tester,
  ) async {
    const channel = MethodChannel('org.anthorum.app/share');
    final messenger = tester.binding.defaultBinaryMessenger;
    final file = await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('shared-');
      addTearDown(() => deleteTempDir(dir));
      return File('${dir.path}/take.m4a')..writeAsStringSync('a list');
    });
    final waiting = [
      {'path': file!.path, 'name': 'take.m4a', 'mime': 'audio/mp4'},
      {'text': 'the next one'},
    ];
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add([call.method, ?call.arguments].join(' '));
      if (call.method != 'getPendingShare') return null;
      return waiting.isEmpty ? null : waiting.removeAt(0);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final storage = _NoAssets();
    final vault = Vault.withStorage(storage);
    await tester.runAsync(() => vault.ensureCreated());
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = vault;
    home.workspace.index = VaultIndex(notesByPath: {}, backlinksByTarget: {});
    home.workspace.notifyListeners();
    await tester.pump();
    unawaited(
      messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('shareAvailable'),
        ),
        (_) {},
      ),
    );
    final attach = find.text('Save as recording');
    await settleUntil(tester, () => attach.evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    await tester.tap(attach);
    final again = find.text('Try again');
    const frame = Duration(milliseconds: 50);
    await settleUntil(tester, () => again.evaluate().isNotEmpty, pump: frame);
    // The next one is offered, and the phone keeps the file.
    final next = find.text('the next one');
    await settleUntil(tester, () => next.evaluate().isNotEmpty, pump: frame);
    expect(next, findsOneWidget);
    expect(calls, ['getPendingShare', 'keepShare share-0', 'getPendingShare']);
    Navigator.of(tester.element(next)).pop();
    await tester.pump(const Duration(seconds: 1));

    storage.broken = false;
    await tester.tap(again);
    final choice = find.text('Save as recording');
    await settleUntil(tester, () => choice.evaluate().isNotEmpty, pump: frame);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(choice);
    const saved = 'shareSaved share-0';
    await settleUntil(tester, () => calls.contains(saved), pump: frame);
    expect(calls.where((call) => call == saved), hasLength(1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}

class _NoAssets extends MemoryVault {
  bool broken = true;

  @override
  Future<void> writeBytes(String path, List<int> bytes) =>
      broken && path.startsWith('assets/')
      ? Future.error(const FileSystemException('no access'))
      : super.writeBytes(path, bytes);
}
