import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/database/note_persistence.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/database/revision_publisher.dart';

void main() {
  test(
    'receive applies, deduplicates, and rejects divergent revisions',
    () async {
      final database = AnthorumDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final first = await persistNoteSource(
        database: database,
        path: 'notes/a.typ',
        source: '#show: tylog.note.with(id: "a", title: "A")\nfirst',
        updatedAtMs: 1,
      );
      final incomingNode = first.node.copyWith(
        content: '#show: tylog.note.with(id: "a", title: "A")\nsecond',
        updatedAtMs: 2,
      );
      final incoming = RevisionData(
        id: 'remote-2',
        entityKind: 'node',
        entityId: 'a',
        parentRevisionId: first.revision.id,
        payloadJson: jsonEncode({'content': incomingNode.content}),
        createdAtMs: 2,
      );

      expect(
        await database.receiveRevision(node: incomingNode, revision: incoming),
        RevisionReceiveResult.applied,
      );
      expect(
        await database.receiveRevision(node: incomingNode, revision: incoming),
        RevisionReceiveResult.duplicate,
      );
      expect(await database.select(database.outboxEntries).get(), hasLength(1));

      final orphan = incoming.copyWith(
        id: 'remote-orphan',
        parentRevisionId: const Value('missing-parent'),
      );
      // A parent that is not here yet is not a fork (AU.9).
      expect(
        await database.receiveRevision(node: incomingNode, revision: orphan),
        RevisionReceiveResult.missingParent,
      );
      final divergent = incoming.copyWith(
        id: 'remote-3',
        parentRevisionId: Value(first.revision.id),
      );
      expect(
        await database.receiveRevision(node: incomingNode, revision: divergent),
        RevisionReceiveResult.conflict,
      );
      // Re-reading the same envelope on the next sync must not re-report.
      expect(
        await database.receiveRevision(node: incomingNode, revision: divergent),
        RevisionReceiveResult.knownConflict,
      );
      expect(await database.select(database.revisions).get(), hasLength(2));
    },
  );

  test(
    'a child read before its parent applies once the parent is in (AU.9)',
    () async {
      final database = AnthorumDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final first = await persistNoteSource(
        database: database,
        path: 'notes/a.typ',
        source: '#show: tylog.note.with(id: "a", title: "A")\nfirst',
        updatedAtMs: 1,
      );
      NodeData node(String text, int at) => first.node.copyWith(
        content: '#show: tylog.note.with(id: "a", title: "A")\n$text',
        updatedAtMs: at,
      );
      RevisionData revision(String id, String parent, int at) => RevisionData(
        id: id,
        entityKind: 'node',
        entityId: 'a',
        parentRevisionId: parent,
        payloadJson: jsonEncode({'content': node(id, at).content}),
        createdAtMs: at,
      );
      final parent = revision('remote-2', first.revision.id, 2);
      final child = revision('remote-3', 'remote-2', 3);
      expect(
        await database.receiveRevision(
          node: node('remote-3', 3),
          revision: child,
        ),
        RevisionReceiveResult.missingParent,
      );
      expect(
        await database.receiveRevision(
          node: node('remote-2', 2),
          revision: parent,
        ),
        RevisionReceiveResult.applied,
      );
      expect(
        await database.receiveRevision(
          node: node('remote-3', 3),
          revision: child,
        ),
        RevisionReceiveResult.applied,
      );
      // The next local save names the newest revision as its parent.
      final saved = await persistNoteSource(
        database: database,
        path: 'notes/a.typ',
        source: '#show: tylog.note.with(id: "a", title: "A")\nlocal',
        updatedAtMs: 4,
      );
      expect(saved.revision.parentRevisionId, 'remote-3');
    },
  );

  test('a highlight read before its parent applies after it', () async {
    final database = AnthorumDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    AnnotationData mark(String quote) => AnnotationData(
      id: 'mark',
      sourceVersionId: 'version',
      page: 1,
      startOffset: 0,
      endOffset: 5,
      quote: quote,
      context: '',
      createdAtMs: 1,
      updatedAtMs: 1,
    );
    RevisionData revision(String id, String? parent, int at) => RevisionData(
      id: id,
      entityKind: 'annotation',
      entityId: 'mark',
      parentRevisionId: parent,
      payloadJson: '{}',
      createdAtMs: at,
    );
    Future<RevisionReceiveResult> receive(String quote, RevisionData r) =>
        database.receiveAnnotationRevision(
          annotation: mark(quote),
          revision: r,
        );
    await database.customStatement('PRAGMA foreign_keys = OFF');
    final child = revision('b', 'a', 2);
    expect(await receive('new', child), RevisionReceiveResult.missingParent);
    expect(
      await receive('old', revision('a', null, 1)),
      RevisionReceiveResult.applied,
    );
    expect(await receive('new', child), RevisionReceiveResult.applied);
    expect((await database.annotationsFor('version')).single.quote, 'new');
    // A real fork still is one.
    final fork = revision('c', 'a', 3);
    expect(await receive('x', fork), RevisionReceiveResult.conflict);
    expect(await receive('x', fork), RevisionReceiveResult.knownConflict);
  });

  test('a removed highlight goes from the other device too', () async {
    final here = AnthorumDatabase(NativeDatabase.memory());
    final there = AnthorumDatabase(NativeDatabase.memory());
    addTearDown(here.close);
    addTearDown(there.close);
    for (final database in [here, there]) {
      await database.customStatement('PRAGMA foreign_keys = OFF');
    }
    const mark = AnnotationData(
      id: 'mark',
      sourceVersionId: 'version',
      page: 1,
      startOffset: 0,
      endOffset: 5,
      quote: 'quote',
      context: '',
      createdAtMs: 1,
      updatedAtMs: 1,
    );
    await here.commitAnnotationEdit(
      annotation: mark,
      revision: RevisionData(
        id: 'a',
        entityKind: 'annotation',
        entityId: 'mark',
        payloadJson: jsonEncode(mark.toJson()),
        createdAtMs: 1,
      ),
    );
    // Removed before anything was sent: both steps still travel.
    await here.deleteAnnotation('mark');
    expect(await here.annotationsFor('version'), isEmpty);
    final files = <List<int>>[];
    await RevisionPublisher(
      here,
    ).materialize(write: (_, bytes) async => files.add(bytes));
    final results = <RevisionReceiveResult>[];
    for (final envelope in files.expand(RevisionPublisher.decodeEnvelopes)) {
      results.add(
        await there.receiveAnnotationRevision(
          annotation: envelope.annotation,
          revision: envelope.revision,
        ),
      );
      if (results.length == 1) {
        expect(await there.annotationsFor('version'), hasLength(1));
      }
    }
    expect(results, [
      RevisionReceiveResult.applied,
      RevisionReceiveResult.applied,
    ]);
    expect(await there.annotationsFor('version'), isEmpty);
  });

  test(
    'a fork mark from out-of-order reading heals when the parent is the head',
    () async {
      final database = AnthorumDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final first = await persistNoteSource(
        database: database,
        path: 'notes/a.typ',
        source: '#show: tylog.note.with(id: "a", title: "A")\nfirst',
        updatedAtMs: 1,
      );
      final next = first.node.copyWith(
        content: '#show: tylog.note.with(id: "a", title: "A")\nnext',
        updatedAtMs: 2,
      );
      final incoming = RevisionData(
        id: 'remote-2',
        entityKind: 'node',
        entityId: 'a',
        parentRevisionId: first.revision.id,
        payloadJson: jsonEncode({'content': next.content}),
        createdAtMs: 2,
      );
      // What older versions wrote when they read this envelope too early.
      await database
          .into(database.databaseMetadata)
          .insert(
            DatabaseMetadataData(
              key: 'revision-fork:remote-2',
              value: '1',
              updatedAtMs: 1,
            ),
          );
      expect(
        await database.receiveRevision(node: next, revision: incoming),
        RevisionReceiveResult.applied,
      );
    },
  );
}
