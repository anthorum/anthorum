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
    final merged = mergeExtensionChoices(
      local: _file({'olt': true, 'scan': true}),
      remote: _file({'scan': false, 'research': true}),
      path: _path,
    );
    expect(_enabled(merged), {'olt': true, 'scan': true, 'research': true});
  });

  test('with a base, the side that switched an extension wins', () {
    final merged = mergeExtensionChoices(
      local: _file({'scan': false, 'news': true}),
      remote: _file({'scan': true, 'news': false}),
      base: _file({'scan': true, 'news': true}),
      path: _path,
    );
    expect(_enabled(merged), {'scan': false, 'news': false});
  });

  test('other keys keep the local copy, filled from the remote', () {
    final merged = mergeExtensionChoices(
      local: _file({'scan': true}, {'purpose': 'lab'}),
      remote: _file({'scan': true}, {'purpose': 'archive', 'note': 'x'}),
      path: _path,
    );
    final json = jsonDecode(utf8.decode(merged!)) as Map;
    expect(json['purpose'], 'lab');
    expect(json['note'], 'x');
  });

  test('other files and unreadable copies are left to the conflict', () {
    expect(
      mergeExtensionChoices(
        local: _file({'scan': true}),
        remote: _file({'scan': false}),
        path: '_system/settings/ai.json',
      ),
      isNull,
    );
    expect(
      mergeExtensionChoices(
        local: utf8.encode('{broken'),
        remote: _file({'scan': false}),
        path: _path,
      ),
      isNull,
    );
  });
}
