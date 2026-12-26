import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

/// What was learned, forgotten and recalled (SL.10).
void main() {
  late Directory root;
  late LocalVaultStorage storage;
  NoteRef page(
    String id,
    String title, {
    String kind = 'person',
    List<String> aliases = const [],
  }) => NoteRef(
    id: id,
    title: title,
    kind: kind,
    aliases: aliases,
    path: 'notes/$id.typ',
    outgoingLinks: const [],
  );
  const day = NoteRef(
    id: 'day',
    title: 'Day',
    kind: 'daily',
    path: 'daily/day.typ',
    outgoingLinks: [],
  );
  final index = VaultIndex(
    notesByPath: {
      for (final note in [
        day,
        page('ekaterina', 'Ekaterina Sample'),
        page('bob', 'Bob Example', aliases: ['Bobby']),
        page('lab-a', 'Workshop', kind: 'place'),
        page('lab-b', 'Workshop', kind: 'place'),
      ])
        note.path: note,
    },
    backlinksByTarget: const {},
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lessons-');
    storage = LocalVaultStorage(root);
    await storage.createDirectory(enrichFeedbackDir);
  });
  tearDown(() => root.delete(recursive: true));

  Future<void> answers(List<String> rows, [String device = 'mac']) =>
      storage.writeText('$enrichFeedbackDir/$device.jsonl', rows.join('\n'));
  String row(
    String decision,
    String surface,
    String entity,
    int minute, {
    String by = 'user',
  }) =>
      '{"decision":"$decision","surface":"$surface","entity":"$entity",'
      '"note":"daily/day.typ","proposed_by":"$by",'
      '"at":"2026-01-05T10:${'$minute'.padLeft(2, '0')}:00.000Z"}';

  Future<List<Lesson>> lessons() async =>
      enrichLessons(index, await loadEnrichLessons(storage));
  Future<EnrichDecision> suggest(String surface, String type) async =>
      resolveMentions(
        EnrichMentions(
          note: day.path,
          contentSha: 'x',
          mentions: [EnrichMention(surface: surface, type: type, line: 1)],
          keywords: const [],
        ),
        day,
        EnrichMemory.build(index, await loadEnrichLessons(storage)),
      ).single;
  Future<void> forget(Lesson lesson, int minute, {bool recall = false}) =>
      forgetLesson(
        storage,
        lesson,
        // Another device than the one that answered.
        device: 'phone',
        now: DateTime.utc(2026, 1, 6, 10, minute),
        recall: recall,
      );

  test('forgetting a learned name changes the next suggestion', () async {
    await answers([row('accept', 'Zuzu', 'ekaterina', 1)]);
    expect((await suggest('Zuzu', 'person')).target?.id, 'ekaterina');
    final lesson = (await lessons()).single;
    expect(lesson.kind, LessonKind.name);
    expect(lesson.page?.title, 'Ekaterina Sample');

    await forget(lesson, 1);
    expect((await suggest('Zuzu', 'person')).target, isNull);
    expect(await lessons(), isEmpty);
    // The answer itself is history and stays in the reports.
    expect(await loadEnrichFeedback(storage), hasLength(1));

    await forget(lesson, 2, recall: true);
    expect((await suggest('Zuzu', 'person')).target?.id, 'ekaterina');
    expect(await lessons(), hasLength(1));
  });

  test('forgetting a no offers the pair again', () async {
    await answers([row('reject', 'Bob', 'bob', 1)]);
    expect((await suggest('Bob', 'person')).target, isNull);
    final lesson = (await lessons()).single;
    expect(lesson.kind, LessonKind.declined);
    await forget(lesson, 1);
    expect((await suggest('Bob', 'person')).target?.id, 'bob');
  });

  test('an answer after forgetting counts again', () async {
    await answers([row('accept', 'Zuzu', 'ekaterina', 1)]);
    await forget((await lessons()).single, 1);
    await answers([
      row('accept', 'Zuzu', 'ekaterina', 1),
      '{"decision":"accept","surface":"Zuzu","entity":"ekaterina",'
          '"note":"n","at":"2026-01-07T10:00:00.000Z"}',
    ]);
    expect((await lessons()).single.times, 1);
  });

  test('case forms of a name are one lesson and go together', () async {
    await answers([
      row('reject', 'Катя', 'ekaterina', 1),
      row('reject', 'Кате', 'ekaterina', 2),
    ]);
    final lesson = (await lessons()).single;
    expect(lesson.surfaces, ['Кате', 'Катя']);
    await forget(lesson, 1);
    final memory = EnrichMemory.build(index, await loadEnrichLessons(storage));
    expect(memory.isRejected('Катю', 'ekaterina'), isFalse);
  });

  test("a page's own name is not a lesson, a shared one is", () async {
    await answers([
      row('accept', 'Bobby', 'bob', 1, by: 'auto'),
      row('accept', 'Workshop', 'lab-a', 2),
      row('accept', 'Zuzu', 'gone', 3),
    ]);
    expect((await lessons()).single.entity, 'lab-a');
  });

  test('a link taken out, a tag and a page that was declined', () async {
    await answers([
      row('accept', 'Zuzu', 'ekaterina', 1, by: 'auto'),
      row('removed', 'Zuzu', 'ekaterina', 2),
      row('reject', 'travel', 'tag:travel', 3),
      row('reject', 'Roma', 'proposed:roma', 4),
      row('ignored', 'Bob', 'bob', 5),
      row('accept', 'work', 'tag:work', 6),
    ]);
    expect(
      [for (final l in await lessons()) (l.kind, l.entity)],
      [
        (LessonKind.declined, 'proposed:roma'),
        (LessonKind.declined, 'tag:travel'),
        (LessonKind.takenOut, 'ekaterina'),
      ],
    );
  });

  test('a forgotten accept is not reported as a removed link', () async {
    await storage.createDirectory('daily');
    await storage.writeText(day.path, 'Met Zuzu today');
    await answers([
      '{"decision":"accept","surface":"Zuzu","entity":"ekaterina",'
          '"note":"${day.path}","linked":true,'
          '"at":"2026-01-05T10:00:00.000Z"}',
    ]);
    Future<int> signals() async => (await findEnrichSignals(
      storage,
      index,
      device: 'mac',
      now: DateTime.utc(2026, 1, 20),
    )).length;
    expect(await signals(), 1);
    await forget((await lessons()).single, 1);
    expect(await signals(), 0);
  });
}
