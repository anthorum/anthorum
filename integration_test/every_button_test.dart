// Presses every button, long press and text field of the app from inside it,
// on a throwaway vault in a folder of its own. Run it with
// `dart run button_walk`, which builds, installs over the test app and collects
// the result; docs/dev/every-button.md says how.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/knowledge_screen.dart';
import 'package:anthorum_core/models.dart' show TaskRef;
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/journal_feed.dart';
import 'package:anthorum/widgets/task_row.dart';
import 'package:button_walk/button_walk.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show IconButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import '../test/support/every_page/every_page.dart';
import '../test/support/main_places.dart';

const _extensions = ['olt', 'scan', 'news', 'family', 'research', 'ai', 'dev'];

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  // The rail and the tools that only a computer shows.
  final desktop = walkOnDesktop();
  final TestVariant<Object?> platforms = desktop
      ? TargetPlatformVariant.only(TargetPlatform.macOS)
      : const DefaultTestVariant();
  testWidgets('every button', variant: platforms, (tester) async {
    // On a phone: handed over with adb, seed/ and config.json. Without one:
    // test/app_shell/every_button_test.dart.
    final folder = walkFolder();
    final box =
        folder ??
        Directory('${(await getExternalStorageDirectory())!.path}/button_walk');
    if (folder != null) {
      tester.view.physicalSize = desktop
          ? const Size(2560, 1600)
          : const Size(1080, 2340);
      tester.view.devicePixelRatio = desktop ? 2 : 3;
      addTearDown(tester.view.reset);
    }
    final given = Directory('${box.path}/seed');
    final seed = folder == null || given.existsSync()
        ? given
        : Directory('test/personas/seed');
    final own = Directory(
      folder == null
          ? '${await PathProviderPlatform.instance.getApplicationSupportPath()}/every_button'
          : '${folder.path}/app',
    );
    if (own.existsSync()) own.deleteSync(recursive: true);
    own.createSync(recursive: true);
    // Settings, database and vault list of this run only: the vaults that the
    // test app already has are not read or changed.
    PathProviderPlatform.instance = _OwnFolders(own.path);
    HttpOverrides.global = OfflineHttp();
    final system = SystemAnswers(
      tester.binding.defaultBinaryMessenger,
      outside: RegExp('anthorum.app/updater'),
      // A microphone that is allowed and hears nothing.
      answers: {
        'com.llfbandit.record/messages': (call) => switch (call.method) {
          'hasPermission' || 'isEncoderSupported' => true,
          _ => null,
        },
      },
      // Our own Android code that opens a system screen.
      outsideCalls: const {
        'org.anthorum.app/': {
          'open',
          'pickTree',
          'requestAccess',
          'openBatterySettings',
          'startSyncForeground',
        },
      },
    );
    final report = await walkIn(
      box,
      tester,
      _Anthorum(tester, own, seed, system),
    );
    system.release();
    await tester.pumpWidget(const SizedBox());
    expect(report['errors'], isEmpty);
    expect(report['problems'], isEmpty);
  }, timeout: Timeout.none);
}

class _Anthorum extends WalkApp {
  _Anthorum(this.tester, this.own, this.seed, this.system);

  final WidgetTester tester;
  final Directory own;
  final Directory seed;
  final SystemAnswers system;
  var _run = 0;
  Directory? _vault;

  /// Also while a page still lies over it.
  dynamic get _home =>
      tester.state(find.byType(HomeScreen, skipOffstage: false));

  @override
  String get package => 'anthorum';

  @override
  Future<void> start(WidgetController _) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 200));
    final old = _vault;
    final vault = _vault = Directory('${own.path}/vault-${++_run}');
    await _copy(seed, vault);
    final choices = File('${vault.path}/_system/settings/extensions.json');
    await choices.parent.create(recursive: true);
    await choices.writeAsString(
      jsonEncode({
        'enabled': {for (final id in _extensions) id: true},
        'inferred': 1,
      }),
    );
    await VaultRegistry(
      File('${own.path}/vaults.json'),
      [
        VaultEntry(
          id: 'every-button-$_run',
          name: 'Every button',
          path: vault.path,
          storageKind: 'app-local',
        ),
      ],
      'every-button-$_run',
      autoUpdate: false,
      keepSyncingAsked: true,
    ).save();
    await tester.pumpWidget(AnthorumApp(key: UniqueKey()));
    final clock = Stopwatch()..start();
    while (clock.elapsed < const Duration(seconds: 60)) {
      await tester.pump(const Duration(milliseconds: 100));
      if (healthy && _home.workspace.index != null) break;
    }
    if (_home.workspace.index == null) {
      throw StateError(
        'The test vault did not open: ${_home.workspace.status}',
      );
    }
    try {
      await old?.delete(recursive: true);
    } on FileSystemException {
      // Still being written by the app that was just closed: left behind.
    }
  }

  @override
  Future<bool> home(WidgetController _) async {
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .popUntil((route) => route.isFirst);
    FocusManager.instance.primaryFocus?.unfocus();
    // The graph keeps its map and filters; the ways begin at the first map.
    _home.resetGraphForTesting();
    // The page that was over it takes a moment to go.
    final journal = mainPlace('Journal').hitTestable();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (journal.evaluate().isNotEmpty) break;
    }
    if (journal.evaluate().isEmpty) return false;
    await tester.tap(journal);
    return true;
  }

  /// Pages that the made-up vault alone doesn't open.
  @override
  Map<String, Future<void> Function()> get doors => {
    for (final MapEntry(key: name, value: open) in everyPage.entries)
      name: () => open(tester.element(find.byType(HomeScreen))),
  };

  @override
  bool get healthy =>
      find.byType(HomeScreen, skipOffstage: false).evaluate().isNotEmpty &&
      tester
              .state(find.byType(HomeScreen, skipOffstage: false))
              // ignore: avoid_dynamic_calls
              .let((dynamic home) => home.workspace.entry?.path) ==
          _vault?.path;

  @override
  bool listsContent(String kind) => _lists.hasMatch(kind);

  static final _lists = RegExp(
    r'^[^|]*(DatabaseScreen|KnowledgeScreen|EntityRelationships|EntityBoard)\|'
    r'|^HomeScreen\|(Agenda|Journal)',
  );

  /// One class for several pages: Search and Problems, all extensions, the
  /// list of them and the part for one.
  @override
  bool titleCounts(String kind) =>
      kind.endsWith('KnowledgeScreen') ||
      kind.endsWith('ExtensionDetailPage') ||
      kind.endsWith('ExtensionsPage');

  /// Links in a note.
  @override
  bool isContent(String label) => label.contains(', in the note');

  @override
  Future<String?> typed(
    WidgetController _,
    EditableTextState field,
    String text,
  ) async {
    // A phone also has to show its keyboard (finding 41 of the P30 round).
    if (Platform.isAndroid) {
      final view = tester.view;
      for (var i = 0; i < 40 && view.viewInsets.bottom == 0; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      if (view.viewInsets.bottom == 0) return 'no keyboard';
    }
    if (field.widget.controller is! AnthorumEditingController) return null;
    final clock = Stopwatch()..start();
    while (clock.elapsed < const Duration(seconds: 6)) {
      await tester.pump(const Duration(milliseconds: 250));
      final path = _home.workspace.note as String?;
      final file = File('${_vault!.path}/$path');
      if (path != null &&
          await file.exists() &&
          (await file.readAsString()).contains(text)) {
        return null;
      }
    }
    return 'the text is not in the file';
  }

  /// Typing into a note that other pages link to (finding 41 of the P30 round
  /// of 23 December 2026), Undo, and Search.
  @override
  Future<Map<String, String?>> check(ButtonWalk walk) async {
    // Kept there at once: a later check that breaks doesn't lose them.
    final results = walk.checks;
    final linked = [
      for (final note in _home.workspace.index.notes)
        if (note.kind != 'daily' &&
            ((_home.workspace.index.backlinksByTarget[note.id] ??
                        _home.workspace.index.backlinksByTarget[note.path] ??
                        const [])
                    as List)
                .isNotEmpty)
          note,
    ];
    if (linked.isEmpty) {
      results['type into a linked note'] = 'no linked note in the test vault';
    } else {
      final note = linked.first;
      unawaited(
        _home.openReferenceForTesting(
              '#tylog.ref-note("${note.id}")[${note.title}]',
            )
            as Future,
      );
      await walk.settle();
      if (_home.workspace.note != note.path) {
        results['open a linked note'] = 'another page is open';
      }
      results['type into a linked note'] = await walk.typeInField();
      final file = File('${_vault!.path}/${note.path}');
      final typed = await file.readAsString();
      if (await walk.pressNamed('Undo')) {
        final clock = Stopwatch()..start();
        var back = false;
        while (!back && clock.elapsed < const Duration(seconds: 6)) {
          await tester.pump(const Duration(milliseconds: 250));
          back = await file.readAsString() != typed;
        }
        results['undo typing'] = back ? null : 'the file did not change';
      } else {
        results['undo typing'] = 'no Undo button on screen';
      }
    }
    if (!await home(tester)) {
      return {...results, 'search': 'the first page did not open'};
    }
    await walk.settle();
    results['tick a task in an earlier day'] = await _tickEarlier();
    // Asked before Search covers the home screen.
    final title = [
      for (final note in _home.workspace.index.notes)
        if (note.kind == 'project') note.title as String,
    ].firstOrNull;
    final task = [
      for (final task in _home.workspace.index.tasks)
        if (task.status == 'todo' && task.recurrence == null) task,
    ].firstOrNull;
    if (title == null) {
      return results..['search'] = 'no project in the test vault';
    }
    await tester.tap(mainPlace('Search'));
    // Search shows its field when its first data is there; until then the
    // journal's own field may still be on screen.
    final field = find.descendant(
      of: find.byType(KnowledgeScreen),
      matching: find.byType(EditableText),
    );
    for (var i = 0; i < 100 && field.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    if (field.evaluate().isEmpty) {
      return results..['search'] = 'no field after 5 seconds';
    }
    await tester.tap(field.first);
    await walk.settle();
    tester
        .state<EditableTextState>(field.first)
        .updateEditingValue(
          TextEditingValue(
            text: title,
            selection: TextSelection.collapsed(offset: title.length),
          ),
        );
    // Once in the field, at least once in the results.
    final hits = find.descendant(
      of: find.byType(KnowledgeScreen),
      matching: find.textContaining(title, findRichText: true),
    );
    var found = false;
    for (var i = 0; i < 20 && !found; i++) {
      await tester.pump(const Duration(milliseconds: 250));
      found = hits.evaluate().length > 1;
    }
    results['search'] = found ? null : 'an existing title is not found';
    if (task == null) {
      return results..['find a task by its text'] = 'no open task in the vault';
    }
    await _query(field.first, task.text as String);
    final named = _tasks((t) => t.id == task.id);
    for (var i = 0; i < 20 && named.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    results['find a task by its text'] = named.evaluate().isEmpty
        ? '"${task.text}" is not among the results'
        : null;
    await _query(field.first, '');
    results['tick a task in Search'] = await _tick(walk);
    return results;
  }

  Future<void> _query(Finder field, String text) async {
    tester
        .state<EditableTextState>(field)
        .updateEditingValue(
          TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: text.length),
          ),
        );
    // The list is built anew while the answers come in.
    await tester.pump(const Duration(seconds: 1));
  }

  Finder _tasks(
    bool Function(TaskRef task) test, [
    Type list = KnowledgeScreen,
  ]) => find.descendant(
    of: find.byType(list),
    matching: find.byWidgetPredicate((w) => w is TaskRow && test(w.task)),
  );

  /// The circle of a task in Search: it writes the file first and shows the
  /// tick when the note is read again, later than the walk looks.
  Future<String?> _tick(ButtonWalk walk) async {
    if (!await walk.pressNamed('All') || !await walk.pressNamed('Tasks')) {
      return 'no filter "Tasks"';
    }
    final open = _tasks((t) => t.status == 'todo' && t.recurrence == null);
    for (var i = 0; i < 20 && open.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    if (open.evaluate().isEmpty) return 'Search lists no open task';
    return _tickRow(
      'Search',
      KnowledgeScreen,
      tester.widget<TaskRow>(open.first).task,
    );
  }

  /// The same in the Journal, in the latest earlier day with an open task.
  Future<String?> _tickEarlier() async {
    final today = DateTime.now().toIso8601String().split('T').first;
    final days = {
      for (final note in _home.workspace.index.notes)
        if (note.kind == 'daily') note.path as String,
    };
    final tasks = [
      for (final task in _home.workspace.index.tasks)
        if (task.status == 'todo' &&
            task.recurrence == null &&
            days.contains(task.notePath) &&
            !task.notePath.contains(today))
          task as TaskRef,
    ]..sort((a, b) => b.notePath.compareTo(a.notePath));
    if (tasks.isEmpty) return 'no earlier day with an open task in the vault';
    final task = tasks.first;
    final day = task.notePath.split('/').last.split('.').first;
    final arrow = find.byKey(ValueKey('journal-arrow-$day'));
    for (var i = 0; i < 20 && arrow.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    if (arrow.evaluate().isEmpty) return '$day is not in the Journal';
    await tester.ensureVisible(arrow);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(arrow);
    final row = _tasks((t) => t.id == task.id, JournalFeed);
    for (var i = 0; i < 20 && row.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    if (row.evaluate().isEmpty) return '"${task.text}" is not shown on $day';
    await tester.ensureVisible(row);
    await tester.pump(const Duration(milliseconds: 250));
    return _tickRow('the Journal', JournalFeed, task);
  }

  Future<String?> _tickRow(String where, Type list, TaskRef task) async {
    final row = _tasks(
      (t) => t.id == task.id && t.notePath == task.notePath,
      list,
    );
    final file = File('${_vault!.path}/${task.notePath}');
    final before = await file.readAsString();
    await tester.tap(
      find.descendant(of: row, matching: find.byType(IconButton)).first,
    );
    final clock = Stopwatch()..start();
    int? written;
    while (clock.elapsed < const Duration(seconds: 60)) {
      await tester.pump(const Duration(milliseconds: 50));
      if (written == null && await file.readAsString() != before) {
        written = clock.elapsedMilliseconds;
      }
      if (row.evaluate().isEmpty ||
          tester.widget<TaskRow>(row).task.status == 'done') {
        final shown = clock.elapsedMilliseconds;
        debugPrint(
          'EVERY_BUTTON tick in $where: file $written ms, list $shown ms',
        );
        if (written == null) return 'ticked, but not in the file';
        return shown > 2000
            ? 'in the file after $written ms, in the list only after $shown ms'
            : null;
      }
    }
    return written == null
        ? 'nothing happened'
        : 'in the file after $written ms, but not in the list after 60 s';
  }

  @override
  List<String> takeOutside() => system.take();
}

extension<T> on T {
  R let<R>(R Function(T it) use) => use(this);
}

Future<void> _copy(Directory from, Directory to) async {
  await to.create(recursive: true);
  await for (final entry in from.list(recursive: true)) {
    final path = '${to.path}${entry.path.substring(from.path.length)}';
    if (entry is Directory) await Directory(path).create(recursive: true);
    if (entry is File) {
      await File(path).parent.create(recursive: true);
      await entry.copy(path);
    }
  }
}

class _OwnFolders extends PathProviderPlatform {
  _OwnFolders(this.root);

  final String root;

  Future<String> _folder(String name) async =>
      (await Directory('$root$name').create(recursive: true)).path;

  @override
  Future<String?> getApplicationSupportPath() => _folder('');
  @override
  Future<String?> getApplicationDocumentsPath() => _folder('');
  @override
  Future<String?> getTemporaryPath() => _folder('/tmp');
  @override
  Future<String?> getApplicationCachePath() => _folder('/cache');
  @override
  Future<String?> getExternalStoragePath() => _folder('/external');
  @override
  Future<String?> getDownloadsPath() => _folder('/downloads');
}
