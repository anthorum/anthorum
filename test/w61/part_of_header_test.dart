// ignore_for_file: depend_on_referenced_packages
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/main.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_storage.dart';
import 'package:anthorum_core/scanner.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show kFamilyOntology, partOfWritesLinks;

import 'package:anthorum/widgets/constants.dart' show ontologyDomains;

import '../support/settle.dart';
import '../w48/typst_compile.dart';

const _prefix = '#import "/_system/tylog.typ" as tylog\n';
const _body = '\n\n= Keep this\nBody with #emph[markup].\n';

String _entity(String id, String title, String kind, String partOf) =>
    '$_prefix#show: tylog.note.with(id: "$id", title: "$title", kind: "$kind", properties: (part_of: ($partOf,)))$_body';

class _FakeNotificationsPlatform extends FlutterLocalNotificationsPlatform
    with MockPlatformInterfaceMixin {
  @override
  Future<void> cancelAll() async {}
}

class _FailingStorage extends VaultStorage {
  final Map<String, Uint8List> _files = {};
  final Set<String> _directories = {''};

  @override
  Future<void> writeBytes(String path, List<int> bytes) async =>
      _files[path] = Uint8List.fromList(bytes);

  @override
  Future<Uint8List> readBytes(String path) async => _files[path]!;
  @override
  Future<bool> exists(String path) async =>
      _files.containsKey(path) || _directories.contains(path);
  @override
  Future<void> createDirectory(String path) async => _directories.add(path);
  @override
  Future<void> delete(String path) async => _files.remove(path);
  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final bytes = _files[path];
    if (bytes == null) return null;
    return VaultStorageEntry(
      path: path,
      isDirectory: false,
      size: bytes.length,
      modified: DateTime.utc(2026, 7, 14),
    );
  }

  @override
  Future<String> hash(String path) async =>
      sha256.convert(_files[path]!).toString();
  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    final prefix = path.isEmpty ? '' : '$path/';
    bool included(String candidate) =>
        candidate.startsWith(prefix) &&
        candidate != path &&
        (recursive || !candidate.substring(prefix.length).contains('/'));
    return [
      for (final directory in _directories)
        if (included(directory))
          VaultStorageEntry(path: directory, isDirectory: true),
      for (final entry in _files.entries)
        if (included(entry.key))
          VaultStorageEntry(
            path: entry.key,
            isDirectory: false,
            size: entry.value.length,
            modified: DateTime.utc(2026, 7, 14),
          ),
    ];
  }
}

Future<(_FailingStorage, dynamic)> _mount(
  WidgetTester tester,
  _FailingStorage storage, [
  String path = 'notes/a.typ',
]) async {
  // A tall surface so the picker sheet builds every row.
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.runAsync(() => Vault.withStorage(storage).ensureCreated());
  final index = await tester.runAsync(() => scanVaultStorage(storage));
  await tester.pumpWidget(
    const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
  );
  await tester.pumpAndSettle();
  final dynamic home = tester.state(find.byType(HomeScreen));
  home.workspace.vault = Vault.withStorage(storage);
  home.workspace.index = index;
  final source = await storage.readText(path);
  home.workspace.replaceNote(path, source);
  home.sourceController.text = source;
  home.richController.loadSource(source);
  home.mode = 'normal';
  home.primaryDestination = 0;
  home.workspace.notifyListeners();
  await tester.pumpAndSettle();
  return (storage, home);
}

Future<void> _emptyStartup() async {}

// The editor saves 400 ms after the last edit; let that timer fire.
Future<void> _flush(WidgetTester tester, _FailingStorage storage) async {
  for (var i = 0; i < 3; i++) {
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
  }
}

/// The text of [path] once the edit that [saved] looks for is in it. Without
/// [saved] the wait is fixed: only where the file must stay as it is.
Future<String> _read(
  WidgetTester tester,
  _FailingStorage s,
  String path, [
  bool Function(String text)? saved,
]) async {
  if (saved == null) {
    await _flush(tester, s);
  } else {
    await settleUntilAsync(
      tester,
      () async => saved(await s.readText(path)),
      pump: const Duration(seconds: 1),
    );
  }
  return s.readText(path);
}

Future<_FailingStorage> _vault() async {
  final storage = _FailingStorage();
  await storage.writeText(
    'notes/lab.typ',
    '$_prefix#show: tylog.note.with(id: "lab", title: "Lab", kind: "organization")',
  );
  await storage.writeText(
    'notes/uni.typ',
    '$_prefix#show: tylog.note.with(id: "uni", title: "University", kind: "place")',
  );
  await storage.writeText(
    'notes/a.typ',
    _entity('a', 'First', 'person', '"[[lab|Lab]]"'),
  );
  await storage.writeText(
    'notes/b.typ',
    _entity('b', 'Second', 'person', '"lab"'),
  );
  return storage;
}

void main() {
  FlutterLocalNotificationsPlatform.instance = _FakeNotificationsPlatform();
  setUp(() => partOfWritesLinks = false);

  testWidgets(
    'Parents offers people and keeps the picked name without a family pack',
    (tester) async {
      final storage = await _vault();
      await storage.writeText(
        'notes/a.typ',
        _entity(
          'a',
          'First',
          'person',
          '"lab"',
        ).replaceFirst('part_of: (', 'parents: ("[[b|Second]]",), part_of: ('),
      );
      await storage.writeText(
        'notes/c.typ',
        _entity('c', 'Third', 'person', '"lab"'),
      );
      await storage.writeText(
        'notes/clip.typ',
        _entity('clip', 'Audio clip', 'recording', '"lab"'),
      );
      final (s, home) = await _mount(tester, storage);
      await tester.tap(find.text('Details (1)'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('link-add-parents')));
      await tester.pumpAndSettle();
      expect(find.text('Audio clip'), findsNothing);
      expect(find.text('University'), findsNothing);
      await tester.tap(find.text('Third').last);
      await tester.pumpAndSettle();
      await _read(tester, s, 'notes/a.typ', (t) => t.contains('[[c|Third]]'));
      home.workspace.notifyListeners();
      await tester.pump();
      expect(find.text('Third'), findsOneWidget);
      expect(find.byKey(const Key('link-remove-b')), findsOneWidget);
      await tester.tap(find.text('Hide details'));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Add parent on a person writes the field of the family tree', (
    tester,
  ) async {
    final storage = await _vault();
    await storage.writeText(
      'notes/c.typ',
      _entity('c', 'Third', 'person', '"lab"'),
    );
    final (s, home) = await _mount(tester, storage);
    home.workspace.enabledExtensions.value = {'family'};
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    for (final (name, link) in [
      ('Second', '[[b|Second]]'),
      ('Third', '[[c|Third]]'),
    ]) {
      await tester.tap(find.byKey(const Key('entity-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add parent'));
      await tester.pumpAndSettle();
      // People only: no organization, no place.
      expect(find.text('University'), findsNothing);
      // Hold the index refresh until Details has shown the saved parent.
      await home.workspace.batchMutations(() async {
        await tester.tap(find.text(name).last);
        await tester.pumpAndSettle();
        if (name == 'Second') {
          await settleUntil(
            tester,
            () => find.text('Details (1)').evaluate().isNotEmpty,
          );
          await tester.tap(find.text('Details (1)'));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('link-remove-b')), findsOneWidget);
          await tester.tap(find.text('Hide details'));
          await tester.pumpAndSettle();
        }
      });
      final text = await _read(
        tester,
        s,
        'notes/a.typ',
        (t) => t.contains(link),
      );
      expect(text, contains(link));
      expect(text, contains('part_of: ("[[lab|Lab]]",)'));
      await settleUntilAsync(
        tester,
        () async => find.byKey(const Key('entity-more')).evaluate().isNotEmpty,
      );
    }
    final saved = scanNote('notes/a.typ', await s.readText('notes/a.typ'));
    expect(
      '${saved.properties['parents']}',
      allOf(contains('b|Second'), contains('c|Third')),
    );
    await _flush(tester, s);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('header parent add preserves existing spelling in default mode', (
    tester,
  ) async {
    final storage = await _vault();
    final (s, home) = await _mount(tester, storage);
    await tester.tap(find.byTooltip('Add parent'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('University').last);
    await tester.pumpAndSettle();
    const parents = '"part_of": ("[[lab|Lab]]", "uni",)';
    expect(
      await _read(tester, s, 'notes/a.typ', (t) => t.contains(parents)),
      contains(parents),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('open Details leave room for the text and the keyboard', (
    tester,
  ) async {
    final storage = await _vault();
    final (_, home) = await _mount(tester, storage);
    ontologyDomains.value = [kFamilyOntology];
    addTearDown(() => ontologyDomains.value = const []);
    home.workspace.notifyListeners();
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(360, 780);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entity-details-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('Hide details'), findsOneWidget);
    for (final (width, height, keyboard) in [
      (360.0, 780.0, 300.0),
      (360.0, 640.0, 330.0),
      (780.0, 360.0, 200.0),
    ]) {
      tester.view.physicalSize = Size(width, height);
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$width x $height');
      expect(
        tester.getSize(find.byKey(const ValueKey('page-content'))).height,
        greaterThan(0),
      );
    }
    tester.view.reset();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hide details'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a link field on an old page keeps what the note got since', (
    tester,
  ) async {
    final storage = await _vault();
    String page(String parents) => _entity(
      'a',
      'First',
      'person',
      '"lab"',
    ).replaceFirst('part_of: (', '"parents": ($parents), part_of: (');
    await storage.writeText('notes/a.typ', page('"[[b|Second]]",'));
    for (final (id, title) in [('c', 'Third'), ('d', 'Fourth')]) {
      await storage.writeText(
        'notes/$id.typ',
        _entity(id, title, 'person', '"lab"'),
      );
    }
    final (s, home) = await _mount(tester, storage);
    ontologyDomains.value = [kFamilyOntology];
    addTearDown(() => ontologyDomains.value = const []);
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entity-details-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('link-remove-b')), findsOneWidget);
    // Read again from the disk: the header still shows Second alone.
    final read = page('"[[b|Second]]", "[[c|Third]]",');
    await storage.writeText('notes/a.typ', read);
    home.workspace.replaceNote('notes/a.typ', read);
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('link-remove-c')), findsNothing);

    await tester.tap(find.byKey(const Key('link-add-parents')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fourth').last);
    await tester.pumpAndSettle();
    await _read(tester, s, 'notes/a.typ', (t) => t.contains('[[d|Fourth]]'));
    var saved = scanNote('notes/a.typ', await s.readText('notes/a.typ'));
    expect(saved.properties['parents'], [
      '[[b|Second]]',
      '[[c|Third]]',
      '[[d|Fourth]]',
    ]);

    await tester.tap(find.byKey(const Key('link-remove-b')));
    await tester.pumpAndSettle();
    await _read(tester, s, 'notes/a.typ', (t) => !t.contains('[[b|Second]]'));
    saved = scanNote('notes/a.typ', await s.readText('notes/a.typ'));
    expect(saved.properties['parents'], ['[[c|Third]]', '[[d|Fourth]]']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Add parent keeps a name that stands beside a link', (
    tester,
  ) async {
    final storage = await _vault();
    await storage.writeText(
      'notes/a.typ',
      _entity('a', 'First', 'person', '"lab"').replaceFirst(
        'part_of: (',
        '"parents": "Anna, [[b|Second]]", part_of: (',
      ),
    );
    await storage.writeText(
      'notes/c.typ',
      _entity('c', 'Third', 'person', '"lab"'),
    );
    final (s, home) = await _mount(tester, storage);
    home.workspace.enabledExtensions.value = {'family'};
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entity-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add parent'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Third').last);
    await tester.pumpAndSettle();
    await _read(tester, s, 'notes/a.typ', (t) => t.contains('[[c|Third]]'));
    await settleUntilAsync(
      tester,
      () async => find.text('Added Third as a parent').evaluate().isNotEmpty,
    );
    final saved = scanNote('notes/a.typ', await s.readText('notes/a.typ'));
    expect(
      '${saved.properties['parents']}',
      allOf(contains('[[Anna]]'), contains('b|Second'), contains('c|Third')),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('header parent add keeps a bare id bare in default mode', (
    tester,
  ) async {
    final storage = await _vault();
    final (s, home) = await _mount(tester, storage, 'notes/b.typ');
    await tester.tap(find.byTooltip('Add parent'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('University').last);
    await tester.pumpAndSettle();
    const parents = '"part_of": ("lab", "uni",)';
    expect(
      await _read(tester, s, 'notes/b.typ', (t) => t.contains(parents)),
      contains(parents),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('link mode writes the full parent list and compiles', (
    tester,
  ) async {
    partOfWritesLinks = true;
    addTearDown(() => partOfWritesLinks = true);
    final storage = await _vault();
    final (s, home) = await _mount(tester, storage, 'notes/b.typ');
    final before = await _read(tester, s, 'notes/b.typ');
    await tester.tap(find.byTooltip('Add parent'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('University').last);
    await tester.pumpAndSettle();
    const parents = '"part_of": ("[[lab|Lab]]", "[[uni|University]]",)';
    final after = await _read(
      tester,
      s,
      'notes/b.typ',
      (t) => t.contains(parents),
    );
    expect(after, contains(parents));
    expect(
      after.replaceFirst(RegExp(r'"part_of": \([^)]*\)'), ''),
      before.replaceFirst(RegExp(r'\(part_of: \([^)]*\)\)'), '()'),
    );
    await expectTypstCompiles(tester, after);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'remove link-form parent matches target; project parent is fixed',
    (tester) async {
      final storage = await _vault();
      final original = _entity('a', 'First', 'person', '"[[lab|Lab]]", "uni"');
      await storage.writeText('notes/a.typ', original);
      final (s, home) = await _mount(tester, storage);
      await tester.longPress(find.text('Lab').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove from Part of'));
      await tester.pumpAndSettle();
      const parents = '"part_of": ("uni",)';
      final changed = await _read(
        tester,
        s,
        'notes/a.typ',
        (t) => t.contains(parents),
      );
      expect(changed, contains(parents));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('removing the last link-form parent removes part_of', (
    tester,
  ) async {
    final storage = await _vault();
    await storage.writeText(
      'notes/a.typ',
      _entity('a', 'First', 'person', '"[[lab|Lab]]"'),
    );
    final (s, home) = await _mount(tester, storage);
    await tester.longPress(find.text('Lab').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from Part of'));
    await tester.pumpAndSettle();
    expect(
      await _read(tester, s, 'notes/a.typ', (t) => !t.contains('part_of')),
      isNot(contains('part_of')),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('removing project-derived parent clears project only', (
    tester,
  ) async {
    final storage = await _vault();
    final original = _entity(
      'a',
      'First',
      'person',
      '"uni"',
    ).replaceFirst('properties:', 'project: "lab", properties:');
    await storage.writeText('notes/a.typ', original);
    final (s, home) = await _mount(tester, storage);
    await tester.longPress(find.text('Lab').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from Part of'));
    await tester.pumpAndSettle();
    final changed = await _read(
      tester,
      s,
      'notes/a.typ',
      (t) => t.contains('project: none'),
    );
    expect(changed, contains('project: none'));
    expect(changed, contains('"part_of": ("uni",)'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('adding an existing link parent does not duplicate it', (
    tester,
  ) async {
    final storage = await _vault();
    final (s, _) = await _mount(tester, storage);
    await tester.tap(find.byTooltip('Add parent'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lab').last);
    await tester.pumpAndSettle();
    // Nothing must change, so no state marks the end: the fixed wait stays.
    expect(
      '[[lab|Lab]]'.allMatches(await _read(tester, s, 'notes/a.typ')).length,
      1,
    );
    await tester.pumpWidget(const SizedBox());
  });

  for (final links in [false, true]) {
    testWidgets('new Contains entity stores canonical parent (links: $links)', (
      tester,
    ) async {
      if (links) {
        partOfWritesLinks = true;
        addTearDown(() => partOfWritesLinks = true);
      }
      final storage = await _vault();
      final (s, home) = await _mount(tester, storage);
      await home.openEntityKindTableForTesting('person', partOfId: 'lab');
      await tester.pumpAndSettle();
      await tester.tap(find.text('New'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Name'),
        'New person',
      );
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      Future<List<VaultStorageEntry>> added() async =>
          (await s.list(path: 'notes'))
              .where(
                (entry) => ![
                  'a.typ',
                  'b.typ',
                  'lab.typ',
                  'uni.typ',
                ].contains(entry.path.split('/').last),
              )
              .toList();
      await settleUntilAsync(
        tester,
        () async => (await added()).isNotEmpty,
        pump: const Duration(seconds: 1),
      );
      final text = await added();
      expect(text, isNotEmpty);
      final created = await _read(
        tester,
        s,
        text.last.path,
        (t) => t.contains('New person'),
      );
      expect(
        created,
        contains(links ? '"part_of": ("[[lab|Lab]]",)' : '"part_of": ("lab",)'),
      );
      expect(created, contains('New person'));
      expect(scanNote(text.last.path, created).partOf, ['lab']);
      await expectTypstCompiles(tester, created);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
