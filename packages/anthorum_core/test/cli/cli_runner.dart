import 'dart:io';

/// The command line, compiled once per test file: `dart run` compiles all of
/// it again for each call, which takes seconds.
class CliRunner {
  CliRunner._(this._folder);

  static Future<CliRunner> build() async {
    final folder = await Directory.systemTemp.createTemp('anthorum_cli_');
    final built = await Process.run(Platform.resolvedExecutable, [
      'compile',
      'kernel',
      'bin/anthorum.dart',
      '-o',
      '${folder.path}/anthorum.dill',
    ]);
    if (built.exitCode != 0) throw StateError('${built.stderr}');
    return CliRunner._(folder);
  }

  final Directory _folder;

  /// The compiled command line, for a test that starts it from a shell.
  String get program => '${_folder.path}/anthorum.dill';

  /// The app folder of the calls: backups and the like go here.
  Directory get app => Directory('${_folder.path}/app');

  Future<ProcessResult> call(
    List<String> arguments, {
    Map<String, String> environment = const {},
  }) => Process.run(
    Platform.resolvedExecutable,
    [program, ...arguments],
    environment: {
      'ANTHORUM_HEAL_SKIP_APP_CHECK': '1',
      'ANTHORUM_REPOSITORY_ROOT': Directory.current.parent.parent.path,
      'ANTHORUM_APP_DIR': app.path,
      'HOME': _folder.path,
      ...environment,
    },
  );

  Future<void> dispose() => _folder.delete(recursive: true);
}
