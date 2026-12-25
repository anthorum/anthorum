import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

const _root = '../..';

FeatureList _list(Map<String, Object> features) =>
    FeatureList.parse(jsonEncode({'features': features}));

Map<String, Object> _feature(List<String> files, {List<String>? surfaces}) => {
  'name': 'Lab loans',
  'group': 'core',
  'files': files,
  'surfaces': ?surfaces,
};

void main() {
  test('the longest entry that fits a file counts', () {
    final list = _list({
      'a': _feature(['lib/', 'lib/x/y.dart']),
      'b': _feature(['lib/x/']),
    });
    expect(list.of('lib/z.dart'), 'a');
    expect(list.of('lib/x/z.dart'), 'b');
    expect(list.of('lib/x/y.dart'), 'a');
    expect(list.of('library.dart'), isNull);
  });

  test('a file, a surface or a guide without a place is named', () {
    final list = _list({
      'a': {
        ..._feature(['lib/a.dart'], surfaces: ['Old']),
        'guides': ['GUIDE.md#There', 'GUIDE.md#Gone', 'NONE.md'],
      },
      'b': _feature(['lib/a.dart']),
    });
    expect(
      list.problems(
        code: ['lib/a.dart', 'lib/new.dart'],
        surfaces: {'New'},
        guides: (path) => path == 'GUIDE.md' ? '# There\n' : null,
      ),
      [
        startsWith('lib/new.dart is in no feature'),
        'lib/a.dart is in a and b',
        contains('no surface "Old"'),
        contains('no heading "Gone"'),
        contains('no guide NONE.md'),
        startsWith('The surface "New" is in no feature'),
      ],
    );
  });

  test('a feature is found by id, name, other name and extension', () {
    final list = _list({
      'olt': {
        ..._feature(const []),
        'also': ['openlabtwin'],
        'extension': 'lab',
      },
    });
    for (final what in ['olt', 'lab-loans', 'OpenLabTwin', 'lab', 'loans']) {
      expect(list.named(what).single.id, 'olt', reason: what);
    }
    expect(list.named('boards'), isEmpty);
  });

  test('a feature lists its settings, vault paths and tests', () {
    const files = {
      'lib/loan.dart':
          "void lend() { settings['loanDays']; read('_system/loans/x.json'); }",
      'test/loan_test.dart': "import '../lib/loan.dart';\nvoid main() {}",
    };
    final list = _list({
      'olt': _feature(['lib/'], surfaces: ['Loans']),
    });
    final text = list.describe(
      list.features.single,
      lines: {'lib/loan.dart': 1},
      pages: {'LoanPage': 'Loans', 'OtherPage': 'Else'},
      users: FileUsers(
        buildRepoMap({
          for (final e in files.entries) e.key: utf8.encode(e.value),
        }, repo: 'a/b'),
        (path) => files[path],
      ),
    );
    expect(text, contains('screens: 1\n  LoanPage\n'));
    expect(text, contains('settings keys: 1\n  loanDays\n'));
    expect(text, contains('vault paths: 1\n  _system/loans/x.json\n'));
    expect(text, contains('tests: 1\n  test/loan_test.dart'));
  });

  test('every code file, surface and guide of this repository has a place', () {
    String? text(String path) {
      final file = File('$_root/$path');
      return file.existsSync() ? file.readAsStringSync() : null;
    }

    final git = Process.runSync('git', [
      '-C', _root, 'ls-files', '-z', '--cached', '--others', //
      '--exclude-standard',
    ], stdoutEncoding: utf8);
    expect(git.exitCode, 0);
    final files = {
      for (final path in (git.stdout as String).split('\x00'))
        if (path.isNotEmpty && FileSystemEntity.isFileSync('$_root/$path'))
          path: File('$_root/$path').readAsBytesSync(),
    };
    final map = jsonDecode(text('design/surface_map.json')!) as Map;
    final list = FeatureList.parse(text('design/features.json')!);
    expect(
      list.problems(
        code: [
          for (final r in auditLedger(files))
            if (r.kind == 'code') r.path,
        ],
        surfaces: {
          for (final m in RegExp(
            r'^  (\w+)\(SurfacePlace',
            multiLine: true,
          ).allMatches(text('lib/surfaces.dart')!))
            m[1]!,
          ...(map['unlisted'] as Map).keys.cast<String>(),
          ...(map['parts'] as Map).keys.cast<String>(),
        },
        guides: text,
      ),
      isEmpty,
    );
    for (final f in list.features) {
      expect(
        f.extension == null ||
            optionalBuiltInExtensions.containsKey(f.extension),
        isTrue,
        reason: '${f.id}: ${f.extension} is no extension',
      );
    }
  }, testOn: '!windows');
}
