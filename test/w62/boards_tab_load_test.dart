import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';

class _MemoryStorage extends VaultStorage {
  final files = <String, Uint8List>{};

  @override
  Future<bool> exists(String path) async =>
      files.containsKey(path) ||
      files.keys.any((key) => key.startsWith('$path/'));
  @override
  Future<void> createDirectory(String path) async {}
  @override
  Future<void> delete(String path) async => files.remove(path);
  @override
  Future<Uint8List> readBytes(String path) async => files[path]!;
  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    files[path] = Uint8List.fromList(bytes);
  }

  @override
  Future<String> hash(String path) async => base64Encode(files[path]!);
  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final bytes = files[path];
    return bytes == null
        ? null
        : VaultStorageEntry(path: path, isDirectory: false, size: bytes.length);
  }

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async => [
    for (final entry in files.entries)
      if (path.isEmpty || entry.key.startsWith('$path/'))
        VaultStorageEntry(
          path: entry.key,
          isDirectory: false,
          size: entry.value.length,
        ),
  ];
}

void main() {
  testWidgets('loads boards from a 20k note index without a visible wait', (
    tester,
  ) async {
    final storage = _MemoryStorage();
    await storage.writeText(
      'boards/saved.board.json',
      jsonEncode({'id': 'saved', 'title': 'Stored board', 'layout': 'free'}),
    );

    final notes = <String, NoteRef>{};
    final tasks = <TaskRef>[];
    for (var project = 0; project < 200; project++) {
      final id = 'project-$project';
      final path = 'projects/$id.typ';
      notes[path] = NoteRef(
        id: id,
        path: path,
        title: 'Project ${project.toString().padLeft(3, '0')}',
        kind: 'project',
        outgoingLinks: const [],
      );
      if (project % 10 == 0) {
        tasks.add(
          TaskRef(
            id: 'task-$project',
            notePath: path,
            text: 'Task',
            project: id,
          ),
        );
      }
      for (var child = 0; child < 99; child++) {
        if (project == 0 && child == 0) continue;
        final childId = '$id-child-$child';
        final childPath = 'projects/$id/child-$child.typ';
        notes[childPath] = NoteRef(
          id: childId,
          path: childPath,
          title: 'Child $project $child',
          outgoingLinks: const [],
          partOf: [id],
        );
      }
    }
    notes['projects/empty.typ'] = const NoteRef(
      id: 'empty-structure',
      path: 'projects/empty.typ',
      title: 'Empty structure',
      kind: 'project',
      outgoingLinks: [],
    );
    expect(notes, hasLength(20000));
    final index = VaultIndex(
      notesByPath: notes,
      backlinksByTarget: const {},
      tasks: tasks,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BoardsTab(storage: storage, index: index),
        ),
      ),
    );
    // Well under a second on a laptop. The limit catches work that grows with
    // the square of the notes; a busy CI machine alone once needed 2.4 s.
    const limit = Duration(seconds: 5);
    final stopwatch = Stopwatch()..start();
    while (find.text('Stored board').evaluate().isEmpty &&
        stopwatch.elapsed < limit) {
      await tester.pump();
    }
    stopwatch.stop();

    expect(find.text('Project 000'), findsOneWidget);
    expect(find.text('Project 010'), findsOneWidget);
    expect(find.text('Project 199'), findsOneWidget);
    expect(find.text('Stored board'), findsOneWidget);
    expect(find.text('Empty structure'), findsNothing);
    expect(stopwatch.elapsed, lessThan(limit));
  });
}
