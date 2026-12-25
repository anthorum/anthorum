import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// How long one page may take to compile before it counts as hanging.
const typstTimeout = Duration(minutes: 1);

/// Runs `typst` with [arguments]. A page that loops forever is stopped after
/// [timeout]: exit code -1 and an error that says so. Throws a
/// [ProcessException] when there is no Typst.
Future<ProcessResult> runTypst(
  List<String> arguments, {
  String executable = 'typst',
  String? workingDirectory,
  Duration timeout = typstTimeout,
}) async {
  final process = await Process.start(
    executable,
    arguments,
    workingDirectory: workingDirectory,
  );
  final text = const Utf8Decoder(allowMalformed: true);
  final out = process.stdout.transform(text).join();
  final err = process.stderr.transform(text).join();
  var stopped = false;
  final timer = Timer(timeout, () {
    stopped = true;
    process.kill(ProcessSignal.sigkill);
  });
  final code = await process.exitCode;
  timer.cancel();
  if (stopped) {
    return ProcessResult(
      process.pid,
      -1,
      '',
      'error: stopped after ${timeout.inSeconds} s, the page may loop forever',
    );
  }
  return ProcessResult(process.pid, code, await out, await err);
}
