import 'dart:io';

import 'package:anthorum/app_mobile/vault_import_flow.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/import/vault_import.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/scan_inspector.dart';
import '../support/settle.dart';

/// The whole import as a person sees it: the folder, what kind of vault it is,
/// and the report.
class _Folder extends FilePickerPlatform {
  _Folder(this.path);
  final String? path;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => path;
}

class _Home implements VaultImportHost {
  _Home(this.context, this.workspace, this.database);
  @override
  final BuildContext context;
  @override
  final WorkspaceController workspace;
  final AnthorumDatabase database;
  var synced = 0;

  @override
  bool get mounted => context.mounted;
  @override
  bool get dirty => false;
  @override
  VaultEntry? get activeRegistryEntry =>
      const VaultEntry(id: 'v', name: 'V', path: '/v');
  @override
  Future<AnthorumDatabase?> databaseForVault(VaultEntry entry) async =>
      database;
  @override
  void rebuild(VoidCallback fn) => fn();
  @override
  void queueCloudSync() => synced++;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<ConvertedVaultNote?> _convert(
  String dialect,
  String path,
  String markdown,
) async {
  if (markdown.trim().isEmpty) return null;
  final stem = path.split('/').last.replaceFirst('.md', '');
  return (
    relPath: 'notes/$stem.typ',
    typst:
        '#import "/_system/anthorum.typ" as anthorum\n\n'
        '#show: anthorum.note.with(id: "$stem", title: "$stem", '
        'kind: "note", properties: ("import_source_name": "$stem.md",))\n\n'
        '= $stem\n\n$markdown',
    title: stem,
    kind: 'note',
    date: null,
    aliases: <String>[],
    referencedAssets: <String>[],
    wikilinkTargets: <String>[],
    diagnostics: <String>[],
  );
}

void main() {
  testWidgets('a vault is chosen, brought in and reported', (tester) async {
    late Directory root;
    late AnthorumDatabase database;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('import_flow_');
      database = AnthorumDatabase(NativeDatabase.memory());
      for (final name in ['old', 'new']) {
        await Directory('${root.path}/$name').create();
      }
      await File('${root.path}/old/Boats.md').writeAsString('Ropes and sails');
      await File('${root.path}/old/Empty.md').writeAsString('');
    });
    addTearDown(
      () => tester.runAsync(() async {
        await database.close();
        await root.delete(recursive: true);
      }),
    );
    final before = FilePickerPlatform.instance;
    addTearDown(() => FilePickerPlatform.instance = before);

    final target = LocalVaultStorage(Directory('${root.path}/new'));
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    )..vault = Vault.withStorage(target);
    addTearDown(workspace.dispose);
    late _Home home;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              home = _Home(context, workspace, database);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    final flow = VaultImportFlow(home, converter: _convert);

    // No folder chosen: nothing happens.
    FilePickerPlatform.instance = _Folder(null);
    await tester.runAsync(flow.importVaultFolder);
    await tester.pump();
    expect(find.byType(Dialog), findsNothing);

    FilePickerPlatform.instance = _Folder('${root.path}/old');
    final done = flow.importVaultFolder();
    await settleUntil(
      tester,
      () => find.text('What kind of vault is this?').evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 100),
    );
    await tester.tap(find.text('Obsidian'));
    await settleUntil(
      tester,
      () => find.text('Pages converted: 1').evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 100),
    );
    expect(find.text('Empty files, left out: 1'), findsOneWidget);
    expect(home.synced, 1);
    final page = await tester.runAsync(
      () => target.readText('notes/Boats.typ'),
    );
    expect(page, contains('Ropes and sails'));
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await done;
  });
}
