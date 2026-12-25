import 'dart:convert';

import 'package:anthorum/nextcloud_sync/line_merge.dart';
import 'package:flutter_test/flutter_test.dart';

const _path = '_system/settings/extensions.json';

List<int> _file(
  Map<String, bool> enabled, [
  Map<String, Object?> extra = const {},
]) => utf8.encode(jsonEncode({...extra, 'enabled': enabled}));

Map<String, Object?> _enabled(List<int>? bytes) =>
    (jsonDecode(utf8.decode(bytes!)) as Map)['enabled'] as Map<String, Object?>;

void main() {
  test('two new vaults paired: an extension on in either copy stays on', () {
    // 2026-12-17: the Mac vault picked Lab, the phone's had its own choices;
    // the first sync stopped on two copies with no common history.
    final merged = mergeSettingsJson(
      local: _file({'olt': true, 'scan': true}),
      remote: _file({'scan': false, 'research': true}),
      path: _path,
    );
    expect(_enabled(merged), {'olt': true, 'scan': true, 'research': true});
  });

  test('with a base, the side that switched an extension wins', () {
    final merged = mergeSettingsJson(
      local: _file({'scan': false, 'news': true}),
      remote: _file({'scan': true, 'news': false}),
      base: _file({'scan': true, 'news': true}),
      path: _path,
    );
    expect(_enabled(merged), {'scan': false, 'news': false});
  });

  test('other keys keep the local copy, filled from the remote', () {
    final merged = mergeSettingsJson(
      local: _file({'scan': true}, {'purpose': 'lab'}),
      remote: _file({'scan': true}, {'purpose': 'archive', 'note': 'x'}),
      path: _path,
    );
    final json = jsonDecode(utf8.decode(merged!)) as Map;
    expect(json['purpose'], 'lab');
    expect(json['note'], 'x');
  });

  test(
    'notes, other folders and unreadable copies are left to the conflict',
    () {
      expect(
        mergeSettingsJson(
          local: _file({'scan': true}),
          remote: _file({'scan': false}),
          path: 'notes/settings.json',
        ),
        isNull,
      );
      expect(
        mergeSettingsJson(
          local: utf8.encode('{broken'),
          remote: _file({'scan': false}),
          path: _path,
        ),
        isNull,
      );
      expect(
        mergeSettingsJson(
          local: utf8.encode('[1]'),
          remote: utf8.encode('{"a": 1}'),
          path: '_system/settings/ai.json',
        ),
        isNull,
      );
    },
  );

  group('any settings file', () {
    const ai = '_system/settings/ai.json';
    List<int> json(Object value) => utf8.encode(jsonEncode(value));
    Object? read(List<int>? bytes) => jsonDecode(utf8.decode(bytes!));

    test('different keys changed on each device both stay', () {
      final merged = mergeSettingsJson(
        local: json({
          'model': 'qwen',
          'tasks': {
            'ocr': {'host': 'pc'},
          },
        }),
        remote: json({
          'model': 'gemma',
          'tasks': {
            'mentions': {'on': true},
          },
        }),
        base: json({'model': 'gemma', 'tasks': {}}),
        path: ai,
      );
      expect(read(merged), {
        'model': 'qwen',
        'tasks': {
          'ocr': {'host': 'pc'},
          'mentions': {'on': true},
        },
      });
    });

    test('a key removed on one side stays removed', () {
      final merged = mergeSettingsJson(
        local: json({'a': 1}),
        remote: json({'a': 1, 'b': 2, 'c': 3}),
        base: json({'a': 1, 'b': 2}),
        path: ai,
      );
      expect(read(merged), {'a': 1, 'c': 3});
    });

    test('lists keep additions from both and drop removals', () {
      final merged = mergeSettingsJson(
        local: json({
          'calendars': ['home', 'work', 'lab'],
        }),
        remote: json({
          'calendars': ['work', 'family'],
        }),
        base: json({
          'calendars': ['home', 'work'],
        }),
        path: '_system/settings/calendars.json',
      );
      expect(read(merged), {
        'calendars': ['work', 'lab', 'family'],
      });
    });

    test('a value both changed differently keeps this device', () {
      final merged = mergeSettingsJson(
        local: json({'model': 'qwen'}),
        remote: json({'model': 'gemma'}),
        base: json({'model': 'ornith'}),
        path: ai,
      );
      expect(read(merged), {'model': 'qwen'});
    });
  });

  test('derived app state merges instead of conflicting', () {
    List<int> json(Object value) => utf8.encode(jsonEncode(value));
    final merged = mergeSettingsJson(
      local: json({
        'clusters': {
          'a': ['n1'],
        },
        'at': '11:32',
      }),
      remote: json({
        'clusters': {
          'b': ['n2'],
        },
        'at': '11:40',
      }),
      path: '_system/clusters/snapshot.json',
    );
    expect(jsonDecode(utf8.decode(merged!)), {
      'clusters': {
        'a': ['n1'],
        'b': ['n2'],
      },
      'at': '11:32',
    });
    final history = mergeSettingsJson(
      local: json([
        {'id': 1},
      ]),
      remote: json([
        {'id': 1},
        {'id': 2},
      ]),
      path: '_system/clusters/history/2026-12-18.json',
    );
    expect(jsonDecode(utf8.decode(history!)), [
      {'id': 1},
      {'id': 2},
    ]);
    expect(
      mergeSettingsJson(
        local: json({'a': 1}),
        remote: json({'a': 2}),
        path: '_system/reading/x.json',
      ),
      isNull,
    );
  });
}
