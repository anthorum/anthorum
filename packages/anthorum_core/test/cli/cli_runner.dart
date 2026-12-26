import 'dart:io';

import '../support/cli.dart';

/// The command line with an app folder and a home of its own.
class CliRunner {
  CliRunner._(this._folder);

  static Future<CliRunner> build() async {
    final folder = await Directory.systemTemp.createTemp('anthorum_cli_');
    return CliRunner._(folder);
  }

  final Directory _folder;

  /// The compiled command line, for a test that starts it from a shell.
  String get program => cliFile;

  /// The app folder of the calls: backups and the like go here.
  Directory get app => Directory('${_folder.path}/app');

  Future<ProcessResult> call(
    List<String> arguments, {
    Map<String, String> environment = const {},
  }) => Process.run(
    Platform.resolvedExecutable,
    [cliFile, ...arguments],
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
