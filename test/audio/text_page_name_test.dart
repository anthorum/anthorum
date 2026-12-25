import 'dart:io';

import 'package:anthorum/audio/audio_note_actions.dart';
import 'package:anthorum/models.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

class _Workspace extends WorkspaceController {
  _Workspace() : super(taskScheduler: TaskScheduler());

  @override
  Future<void> refreshIndex({
    bool updateStatus = true,
    bool always = false,
  }) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a page of the same name is left alone and the text gets its own',
    () async {
      final root = await Directory.systemTemp.createTemp('text_page_');
      addTearDown(() => deleteTempDir(root));
      final workspace = _Workspace()..vault = Vault(root);
      addTearDown(workspace.dispose);
      const own = 'My own thoughts\n';
      final mine = File('${root.path}/notes/Rehearsal (EN).typ');
      await mine.create(recursive: true);
      await mine.writeAsString(own);
      const audio = NoteRef(
        id: 'recording',
        title: 'Rehearsal',
        path: 'notes/recording.typ',
        kind: 'audio',
        outgoingLinks: [],
      );

      final path = await createAudioTextPage(workspace, audio, 'en', ['Hello']);
      expect(path, 'notes/Rehearsal (EN) 2.typ');
      expect(await workspace.readNote(path), contains('- Hello'));
      expect(await mine.readAsString(), own);

      // After a restart the same page is found again, not a third one.
      final reopened = _Workspace()..vault = Vault(root);
      addTearDown(reopened.dispose);
      expect(await createAudioTextPage(reopened, audio, 'en', ['x']), path);
    },
  );
}
