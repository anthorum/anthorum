@TestOn('!windows')
library;

import 'dart:async';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

class _Silent implements TypstEngine {
  var stopped = false;

  @override
  Future<Object?> request(Map<String, Object?> request) async => stopped
      ? throw StateError('anthorum-engine stopped')
      : {
          'pages': [
            {'svg': '<svg/>', 'width': 1, 'height': 1},
          ],
        };

  @override
  Future<void> close() async {}
}

void main() {
  Future<TypstEngineProcess> engine(String script, {Duration? timeout}) async {
    final process = await Process.start('sh', ['-c', script]);
    addTearDown(process.kill);
    return TypstEngineProcess(
      process,
      timeout: timeout ?? const Duration(seconds: 10),
    );
  }

  test('a request without an answer fails, later ones work (25.7)', () async {
    // Swallows the first request, answers the second.
    final process = await engine(
      "read a; read b; echo '{\"id\": 2, \"result\": \"ok\"}'; cat >/dev/null",
      timeout: const Duration(milliseconds: 500),
    );
    await expectLater(process.request({'op': 'check'}), throwsStateError);
    expect(await process.request({'op': 'check'}), 'ok');
  });

  test('a request to an engine that stopped fails at once (25.7)', () async {
    final process = await engine('exit 0');
    await expectLater(process.request({'op': 'check'}), throwsStateError);
    await expectLater(process.request({'op': 'check'}), throwsStateError);
  });

  test('broken output is skipped, the answer after it arrives', () async {
    final process = await engine(
      "read a; printf '\\377\\n[1]\\n'; "
      "echo '{\"id\": 1, \"result\": \"ok\"}'; cat >/dev/null",
    );
    expect(await process.request({'op': 'check'}), 'ok');
  });

  test(
    'the preview keeps its pages and says that the engine stopped',
    () async {
      final silent = _Silent();
      final preview = await PreviewServer.start(silent, '/v/a.typ');
      addTearDown(preview.close);
      await preview.refresh();
      silent.stopped = true;
      await preview.refresh();
      expect(
        (preview.diagnostics.single as Map)['message'],
        'anthorum-engine stopped',
      );
    },
  );
}
