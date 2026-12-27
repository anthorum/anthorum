import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/unsaved_text.dart';

import '../support/temp_dir.dart';

void main() {
  late Directory folder;
  setUp(() async {
    folder = await Directory.systemTemp.createTemp('anthorum-unsaved-');
  });
  tearDown(() => deleteTempDir(folder));

  UnsavedText page(String path, String text) =>
      (path: path, text: text, known: ['before']);

  test('text comes back for its own vault only', () async {
    final store = UnsavedTextStore(Directory('${folder.path}/new'));
    expect(await store.left('home'), isEmpty);
    store
      ..keep('home', page('notes/a.typ', 'first'))
      ..keep('home', page('notes/a.typ', 'typed later'))
      ..keep('work', page('notes/a.typ', 'other vault'));
    final left = await store.left('home');
    expect(left, hasLength(1));
    expect(left.single.$2.path, 'notes/a.typ');
    expect(left.single.$2.text, 'typed later');
    expect(left.single.$2.known, ['before']);

    store.drop('home', 'notes/a.typ');
    store.drop('home', 'notes/a.typ'); // gone already
    expect(await store.left('home'), isEmpty);
    expect(await store.left('work'), hasLength(1));
  });

  test('a later start keeps what an earlier one left', () async {
    UnsavedTextStore(folder).keep('home', page('notes/a.typ', 'old start'));
    await Future<void>.delayed(const Duration(milliseconds: 2));
    UnsavedTextStore(folder)
      ..keep('home', page('notes/a.typ', 'new start'))
      ..drop('home', 'notes/a.typ');
    final left = await UnsavedTextStore(folder).left('home');
    expect([for (final (_, page) in left) page.text], ['old start']);
  });

  test(
    'what waits when a vault opens is not dropped by a later save',
    () async {
      final store = UnsavedTextStore(folder)
        ..keep('home', page('notes/a.typ', 'refused'))
        ..startAnew()
        ..keep('home', page('notes/a.typ', 'typed later'))
        ..drop('home', 'notes/a.typ');
      final left = await store.left('home');
      expect([for (final (_, page) in left) page.text], ['refused']);
    },
  );

  test('a damaged file does not hide the others', () async {
    final store = UnsavedTextStore(folder)
      ..keep('home', page('notes/a.typ', 'a'))
      ..keep('home', page('notes/b.typ', 'b'));
    final (file, damaged) = (await store.left('home')).first;
    await file.writeAsString('{"path": ');
    final left = await store.left('home');
    expect(left, hasLength(1));
    expect(left.single.$2.path, isNot(damaged.path));
  });
}
