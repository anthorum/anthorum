import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/boards_tab.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('boards-fab');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => deleteTempDir(dir));

  testWidgets(
    'the Boards tab has no New whiteboard / GitHub project board rows (W67.A2-4)',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BoardsTab(
              storage: storage,
              index: null,
              githubClient: () async => throw StateError('unused'),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('New whiteboard'), findsNothing);
      expect(find.text('New GitHub project board'), findsNothing);
    },
  );
}
