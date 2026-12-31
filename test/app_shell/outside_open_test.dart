// "Open with" and Share of a book or PDF lead to the reader, with the
// extension off and nothing written (NU.3).
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/open_requests.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/outside_reader.dart';
import 'package:anthorum/workspace_controller.dart';

import '../support/notifications.dart';
import 'support/mobile_home.dart';

void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();

  for (final way in ['Open with', 'Share']) {
    for (final name in ['manual.pdf', 'made-up.azw3']) {
      testWidgets('$way: $name opens for reading', (tester) async {
        final check = outsidePdfCheck;
        outsidePdfCheck = (_) async => true;
        final view = outsidePdfView;
        outsidePdfView = (_, name, bar) =>
            Scaffold(body: Text(name), bottomNavigationBar: bar);
        addTearDown(() {
          outsidePdfCheck = check;
          outsidePdfView = view;
        });
        late Directory folder;
        late String path;
        await tester.runAsync(() async {
          folder = await Directory.systemTemp.createTemp('outside');
          path = '${folder.path}/$name';
          await File(path).writeAsBytes(
            name.endsWith('.pdf')
                ? '%PDF-1.4'.codeUnits
                : await File(
                    'packages/anthorum_core/test/fixtures/books/made-up.azw3',
                  ).readAsBytes(),
          );
        });
        addTearDown(() => folder.deleteSync(recursive: true));

        var share = way == 'Share' ? {'path': path, 'name': name} : null;
        const channel = MethodChannel('org.anthorum.app/share');
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method != 'getPendingShare') return null;
          final given = share;
          share = null;
          return given;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        final home = await mountToday(tester, const Size(400, 900));
        final storage = home.workspace.vault.storage as GatedStorage;
        home.workspace.enabledExtensions.value = <String>{};
        home.vaultRegistry = VaultRegistry(File('${folder.path}/vaults.json'), [
          const VaultEntry(id: 'mine', name: 'My notes', path: '/nowhere'),
        ], 'mine');
        final before = storage.files.keys.toSet();
        if (way == 'Share') {
          // Not awaited: it ends once the file is read, which needs the pumps
          // below.
          unawaited(
            messenger.handlePlatformMessage(
              channel.name,
              channel.codec.encodeMethodCall(
                const MethodCall('shareAvailable'),
              ),
              (_) {},
            ),
          );
        } else {
          OpenRequests.instance.add([path]);
        }
        for (
          var i = 0;
          i < 300 && find.text('Keep in My notes').evaluate().isEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(find.text('Not saved yet'), findsOneWidget);
        expect(find.text('Keep in My notes'), findsOneWidget);
        expect(storage.files.keys.toSet(), before);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  // The phone keeps the share until it has an answer, so that it is there
  // again when Android closes the app over the reader.
  for (final end in [
    'Keep',
    'closing',
    'a damaged file',
    'closing while it is kept',
    'closing while it can not be kept',
    'a vault of their own is open',
  ]) {
    testWidgets('a shared PDF stays with the phone until: $end', (
      tester,
    ) async {
      final check = outsidePdfCheck;
      outsidePdfCheck = (_) async => end != 'a damaged file';
      final view = outsidePdfView;
      outsidePdfView = (_, name, bar) =>
          Scaffold(body: Text(name), bottomNavigationBar: bar);
      addTearDown(() {
        outsidePdfCheck = check;
        outsidePdfView = view;
      });
      final folder = Directory.systemTemp.createTempSync('outside');
      addTearDown(() => folder.deleteSync(recursive: true));
      final path = '${folder.path}/manual.pdf';
      File(path).writeAsBytesSync('%PDF-1.4'.codeUnits);

      Map<String, String>? share = {'path': path, 'name': 'manual.pdf'};
      final calls = <String>[];
      const channel = MethodChannel('org.anthorum.app/share');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'getPendingShare') {
          calls.add('${call.method} ${call.arguments}');
          return null;
        }
        final given = share;
        share = null;
        return given;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final home = await mountToday(tester, const Size(400, 900));
      home.workspace.enabledExtensions.value = <String>{};
      home.vaultRegistry = VaultRegistry(File('${folder.path}/vaults.json'), [
        const VaultEntry(id: 'mine', name: 'My notes', path: '/nowhere'),
      ], 'mine');
      calls.clear();
      Future<void> until(bool Function() done) async {
        for (var i = 0; i < 300 && !done(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      unawaited(
        messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(const MethodCall('shareAvailable')),
          (_) {},
        ),
      );
      if (end == 'a damaged file') {
        await until(() => find.text('Attach to today').evaluate().isNotEmpty);
        expect(find.text('Attach to today'), findsOneWidget);
        expect(find.textContaining('may be damaged'), findsOneWidget);
        expect(find.byType(OutsideReaderScreen), findsNothing);
        expect(calls, isEmpty);
      } else {
        await until(
          () =>
              calls.isNotEmpty &&
              find.text('Not saved yet').evaluate().isNotEmpty,
        );
        await tester.pump(const Duration(seconds: 1));
        expect(calls, ['keepShare share-0']);
        expect(find.text('Not saved yet'), findsOneWidget);
        if (end == 'a vault of their own is open') {
          final storage = home.workspace.vault.storage as GatedStorage;
          final before = storage.files.keys.toSet();
          home.workspace.groupReadOnly = true;
          for (final button in ['Keep in My notes', 'Copy text to my pages']) {
            await tester.tap(find.text(button));
            await until(() => find.byType(SnackBar).evaluate().isNotEmpty);
            expect(find.text(WorkspaceController.readsOnlyLine), findsWidgets);
            await tester.pump(const Duration(seconds: 1));
            ScaffoldMessenger.of(
              tester.element(find.byType(OutsideReaderScreen)),
            ).removeCurrentSnackBar();
            await tester.pump();
          }
          expect(storage.files.keys.toSet(), before);
          expect(calls, ['keepShare share-0']);
          home.workspace.groupReadOnly = false;
        }
        final fails = end == 'closing while it can not be kept';
        (home.workspace.vault.storage as GatedStorage).failWrites = fails;
        if (end != 'closing') {
          await tester.tap(find.text('Keep in My notes'));
        }
        if (end.startsWith('closing')) {
          tester.state<NavigatorState>(find.byType(Navigator).first).pop();
        }
        if (fails) {
          await until(() => find.byType(SnackBar).evaluate().isNotEmpty);
          expect(find.textContaining('keep manual.pdf'), findsWidgets);
          await tester.pump(const Duration(seconds: 1));
          // Not in the vault: the phone still has it.
          expect(calls, ['keepShare share-0']);
          await tester.pumpWidget(const SizedBox());
          return;
        }
        await until(() => calls.length > 1);
        expect(calls, ['keepShare share-0', 'shareSaved share-0']);
      }
      await tester.pumpWidget(const SizedBox());
    });
  }
}
