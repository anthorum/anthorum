// Presses every button, long press and text field of the app from inside it,
// on a throwaway vault in a folder of its own. Run it with
// tool/every_button.py, which builds, installs over the test app and collects
// the result; docs/dev/every-button.md says how.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/knowledge_screen.dart';
import 'package:anthorum/models.dart' show TaskRef;
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/journal_feed.dart';
import 'package:anthorum/widgets/task_row.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show IconButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import '../test/support/main_places.dart';
import 'support/button_walk.dart';

const _extensions = ['olt', 'scan', 'news', 'family', 'research', 'ai', 'dev'];

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('every button', (tester) async {
    // Handed over with adb: seed/, screen_inventory.json, config.json.
    final box = Directory(
      '${(await getExternalStorageDirectory())!.path}/every_button',
    );
    final config =
        jsonDecode(File('${box.path}/config.json').readAsStringSync()) as Map;
    final inventory =
        jsonDecode(File('${box.path}/screen_inventory.json').readAsStringSync())
            as Map;
    final results = File('${box.path}/results.jsonl');
    final resume = config['resume'] == true;
    final finished = resume && results.existsSync()
        ? _finished(results.readAsLinesSync())
        : <String>{};
    final sink = results.openSync(
      mode: resume ? FileMode.append : FileMode.write,
    );

    final base = PathProviderPlatform.instance;
    final own = Directory(
      '${await base.getApplicationSupportPath()}/every_button',
    );
    if (own.existsSync()) own.deleteSync(recursive: true);
    own.createSync(recursive: true);
    // Settings, database and vault list of this run only: the vaults that the
    // test app already has are not read or changed.
    PathProviderPlatform.instance = _OwnFolders(own.path);
    HttpOverrides.global = _Offline();
    final system = _System(tester.binding.defaultBinaryMessenger);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final semantics = tester.ensureSemantics();

    final minutes = config['minutes'] as num?;
    final walk = ButtonWalk(
      tester,
      _Anthorum(tester, own, Directory('${box.path}/seed'), system, {
        ...(inventory['framed'] as Map).keys.cast<String>(),
        ...(inventory['unframed'] as Map).keys.cast<String>(),
      }),
      limit: minutes == null ? null : Duration(seconds: (minutes * 60).round()),
      checkFirst: !resume,
      repeats: config['repeats'] == true,
      finished: finished,
      starts: [
        for (final path in config['starts'] as List? ?? const [])
          [
            for (final step in path as List)
              (step[0] as String, Press.values.byName(step[1] as String)),
          ],
      ],
      // Written through at once: the last line survives a crash of the app.
      log: (line) => sink
        ..writeStringSync('$line\n')
        ..flushSync(),
    );
    final report = await walk.run();
    semantics.dispose();
    system.release();
    sink.closeSync();
    await tester.pumpWidget(const SizedBox());
    expect(report['errors'], isEmpty);
    expect(report['problems'], isEmpty);
  }, timeout: Timeout.none);
}

/// The presses that are done, and those that ended the app: both are not
/// pressed again.
Set<String> _finished(List<String> lines) => {
  for (final line in lines)
    if (_event(line) case {'event': 'press' || 'done', 'id': final String id})
      id,
};

Map<String, Object?> _event(String line) {
  try {
    return jsonDecode(line) as Map<String, Object?>;
  } on FormatException {
    return const {}; // cut off when the app died
  }
}

class _Anthorum extends WalkApp {
  _Anthorum(this.tester, this.own, this.seed, this.system, this.screens);

  final WidgetTester tester;
  final Directory own;
  final Directory seed;
  final _System system;
  final Set<String> screens;
  var _run = 0;
  Directory? _vault;

  dynamic get _home => tester.state(find.byType(HomeScreen));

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
    await tester.pump(const Duration(milliseconds: 50));
    final journal = mainPlace('Journal').hitTestable();
    if (journal.evaluate().isEmpty) return false;
    await tester.tap(journal);
    return true;
  }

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

  @override
  List<String> pages(WidgetController _) {
    final found = <String>[];
    void visit(Element element) {
      final name = '${element.widget.runtimeType}';
      if (screens.contains(name)) found.add(name);
      element.debugVisitOnstageChildren(visit);
    }

    tester.binding.rootElement?.visitChildren(visit);
    // The home screen is under everything; the innermost page is on top.
    return found.length > 2 ? found.sublist(found.length - 2) : found;
  }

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

/// Answers for the system: whatever would open another app, a picker or a
/// permission question is written down and answered as cancelled, and logins
/// are kept in memory, away from the test app's own.
class _System {
  _System(this.messenger) {
    messenger.allMessagesHandler = _handle;
  }

  final TestDefaultBinaryMessenger messenger;
  final _asked = <String>[];
  final _secrets = <String, String>{};

  static const _codec = StandardMethodCodec();
  static const _secure = 'plugins.it_nomads.com/flutter_secure_storage';
  static final _outside = RegExp(
    'url_launcher|plus/share|filepicker|file_picker|mobile_scanner'
    '|record|local_notifications|anthorum.app/updater',
  );

  /// Calls of Flutter itself that leave the app.
  static const _leaves = {
    'SystemNavigator.pop',
    'Share.invoke',
    'SearchWeb.invoke',
    'LookUp.invoke',
  };

  /// Calls of our own Android code that open a system screen.
  static const _ownOutside = {
    'open',
    'pickTree',
    'requestAccess',
    'openBatterySettings',
    'startSyncForeground',
  };

  List<String> take() {
    final all = _asked.toSet().toList();
    _asked.clear();
    return all;
  }

  void release() => messenger.allMessagesHandler = null;

  Future<ByteData?>? _handle(
    String channel,
    MessageHandler? handler,
    ByteData? message,
  ) {
    if (channel == _secure) return Future.value(_secret(message));
    // The menu of a selected text lists other apps (a translator, a chat):
    // it gets none, because a press would hand them the text.
    if (channel == 'flutter/processtext') {
      return Future.value(_codec.encodeSuccessEnvelope(<Object?, Object?>{}));
    }
    if (channel == 'flutter/platform') {
      final method = const JSONMethodCodec().decodeMethodCall(message).method;
      if (_leaves.contains(method)) {
        _asked.add(method);
        return Future.value(
          const JSONMethodCodec().encodeSuccessEnvelope(null),
        );
      }
    }
    if (channel.contains('.pigeon.')) {
      if (channel.contains('camera_android') &&
          channel.endsWith('requestCameraPermissions')) {
        _asked.add('camera');
        // No answer: the page stays as it is while the question is open.
        return Completer<ByteData?>().future;
      }
      if (_outside.hasMatch(channel)) {
        _asked.add(channel.split('.').last);
        // Pigeon: a list with the answer. True: it was opened.
        return Future.value(const StandardMessageCodec().encodeMessage([true]));
      }
    } else if (_outside.hasMatch(channel) ||
        channel.startsWith('org.anthorum.app/') &&
            _ownOutside.contains(_codec.decodeMethodCall(message).method)) {
      _asked.add('${channel.split('/').last} ${_method(message)}');
      return Future.value(_codec.encodeSuccessEnvelope(null));
    }
    return handler != null
        ? handler(message)
        : messenger.delegate.send(channel, message);
  }

  String _method(ByteData? message) {
    try {
      return _codec.decodeMethodCall(message).method;
    } catch (_) {
      return '';
    }
  }

  ByteData _secret(ByteData? message) {
    final call = _codec.decodeMethodCall(message);
    final arguments = call.arguments as Map? ?? const {};
    final key = arguments['key'] as String?;
    Object? answer;
    switch (call.method) {
      case 'read':
        answer = _secrets[key];
      case 'write':
        _secrets[key!] = arguments['value'] as String;
      case 'delete':
        _secrets.remove(key);
      case 'deleteAll':
        _secrets.clear();
      case 'readAll':
        answer = {..._secrets};
      case 'containsKey':
        answer = _secrets.containsKey(key);
    }
    return _codec.encodeSuccessEnvelope(answer);
  }
}

/// No press reaches the internet: nothing is downloaded, published or sent.
class _Offline extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..connectionFactory = (uri, proxyHost, proxyPort) =>
            throw SocketException('Offline in this test', port: uri.port);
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
