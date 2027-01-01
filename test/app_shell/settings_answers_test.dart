import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum_core/models.dart';
import 'package:anthorum/processing_jobs.dart';
import 'package:anthorum/widgets/entity_header.dart';
import 'package:anthorum/widgets/settings/device_only_switch.dart';
import 'package:anthorum_core/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Files in memory. A path in [removed] is in the list and gone when read, as
/// when a sync takes it away in between.
class _Files extends Fake implements VaultStorage {
  @override
  Object get syncIdentity => this;

  final files = <String, String>{};
  final removed = <String>{};

  @override
  Future<bool> exists(String path) async =>
      files.keys.any((key) => key == path || key.startsWith('$path/'));

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    final names = <String, bool>{};
    for (final file in {...files.keys, ...removed}) {
      if (!file.startsWith('$path/')) continue;
      final tail = file.substring(path.length + 1);
      final child = recursive ? tail : tail.split('/').first;
      names['$path/$child'] = child != tail;
    }
    return [
      for (final MapEntry(:key, :value) in names.entries)
        VaultStorageEntry(path: key, isDirectory: value),
    ];
  }

  @override
  Future<String> readText(String path) async =>
      files[path] ?? (throw StateError('No file $path'));

  @override
  Future<void> writeText(String path, String value) async =>
      files[path] = value;

  @override
  Future<bool> existsNow(String path) => exists(path);

  @override
  Future<Uint8List> readBytesNow(String path) async =>
      utf8.encode(await readText(path));

  @override
  Future<void> writeBytes(String path, List<int> bytes) =>
      writeText(path, utf8.decode(bytes));

  @override
  Future<void> createDirectory(String path) async {}

  @override
  Future<void> delete(String path, {bool recursive = false}) async =>
      files.remove(path);
}

void main() {
  test(
    'a job that a sync removes meanwhile does not hide the others',
    () async {
      final storage = _Files()
        ..files['_system/jobs/articles/a.json'] =
            '{"status":"failed","reason":"E42","error":"stack of the worker"}'
        ..removed.add('_system/jobs/articles/b.json');
      final jobs = ProcessingJobs();
      addTearDown(jobs.dispose);
      await jobs.refresh(storage);
      expect(jobs.error, isNull);
      final job = jobs.jobs.single;
      expect(job.failureReason, 'the computer could not finish it');
      expect(job.failureDetails, contains('stack of the worker'));
    },
  );

  testWidgets('turning "This device only" off asks first', (tester) async {
    const shared = '_system/settings/reading.json';
    final storage = _Files()..files[shared] = '{"size":1}';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeviceOnlySwitch(storage: storage, sharedPath: shared),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    final own = storage.files.keys.singleWhere((path) => path != shared);
    storage.files[own] = '{"size":2}';

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(storage.files[shared], '{"size":1}');
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use everywhere'));
    await tester.pumpAndSettle();
    expect(storage.files[shared], '{"size":2}');
  });

  testWidgets('a GitHub address that is not one stays when Details closes', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityHeader(
            note: const NoteRef(
              id: 'p2',
              path: 'projects/shed.typ',
              title: 'Shed',
              kind: 'project',
              outgoingLinks: [],
            ),
            onOpenUrl: (_) {},
            onGithubChanged: (_) => fail('nothing to save'),
          ),
        ),
      ),
    );
    Future<void> details() async {
      await tester.tap(find.byKey(const Key('entity-details-toggle')));
      await tester.pumpAndSettle();
    }

    await details();
    await tester.enterText(
      find.widgetWithText(TextField, 'GitHub address'),
      'not an address',
    );
    await details();
    expect(find.text('not an address'), findsNothing);
    await details();
    expect(find.text('not an address'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a GitHub address is saved on leaving the field', (tester) async {
    final saved = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntityHeader(
            note: const NoteRef(
              id: 'p1',
              path: 'projects/roof.typ',
              title: 'Roof',
              kind: 'project',
              outgoingLinks: [],
            ),
            onOpenUrl: (_) {},
            onGithubChanged: saved.add,
          ),
        ),
      ),
    );
    final field = find.descendant(
      of: find.byKey(const ValueKey('github-p1')),
      matching: find.byType(TextField),
    );
    if (field.evaluate().isEmpty) {
      await tester.tap(find.textContaining('Details'));
      await tester.pumpAndSettle();
    }
    Future<void> type(String text) async {
      await tester.enterText(field, text);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
    }

    await type('not an address');
    expect(saved, isEmpty);
    expect(find.text('For example name/project'), findsOneWidget);
    await type('ana/roof');
    expect(saved, ['ana/roof']);
    // Left while still typing.
    await tester.enterText(field, 'ana/shed');
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(saved, ['ana/roof', 'ana/shed']);
  });
}
