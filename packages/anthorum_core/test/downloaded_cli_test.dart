import 'dart:io';

import 'package:test/test.dart';

void main() {
  test(
    'compiled CLI finds Typst assets beside it outside the checkout',
    () async {
      final temp = await Directory.systemTemp.createTemp('anthorum_download_');
      addTearDown(() => temp.delete(recursive: true));
      final bundle = Directory('${temp.path}/bundle')..createSync();
      final executable = '${bundle.path}/tylog';
      final compile = await Process.run(Platform.resolvedExecutable, [
        'compile',
        'exe',
        'bin/anthorum.dart',
        '-o',
        executable,
      ]);
      expect(
        compile.exitCode,
        0,
        reason: '${compile.stdout}\n${compile.stderr}',
      );
      final copy = await Process.run('cp', ['-R', '../../typst', bundle.path]);
      expect(copy.exitCode, 0, reason: copy.stderr.toString());

      final environment = Map<String, String>.of(Platform.environment)
        ..remove('ANTHORUM_REPOSITORY_ROOT');
      final result = await Process.run(
        executable,
        ['init', '${temp.path}/vault'],
        workingDirectory: temp.path,
        environment: environment,
        includeParentEnvironment: false,
      );
      expect(result.exitCode, 0, reason: result.stderr.toString());
      expect(File('${temp.path}/vault/_system/tylog.typ').existsSync(), isTrue);
    },
  );
}
