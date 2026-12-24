import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

NoteRef _page({
  String id = 'words',
  List<String> tags = const ['flashcards'],
}) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: 'Words',
  outgoingLinks: const [],
  tags: tags,
);

String _source(String body) =>
    '#import "/_system/anthorum.typ" as anthorum\n\n'
    '#show: anthorum.note.with(\n  id: "words",\n'
    '  title: "Words :: of the week",\n  tags: ("flashcards",),\n)\n\n$body\n';

List<(String, String)> _sides(String body) => [
  for (final card in flashcardsIn(_page(), _source(body)))
    (card.front, card.back),
];

String _id(String front) =>
    flashcardsIn(_page(), _source('$front :: x')).single.id;

void main() {
  group('cards of a page', () {
    test('a line with :: is a card, with ::: one each way', () {
      expect(
        _sides('= Words\n\n- obrigado :: thank you\nbom dia ::: good morning'),
        [
          ('obrigado', 'thank you'),
          ('bom dia', 'good morning'),
          ('good morning', 'bom dia'),
        ],
      );
    });

    test('markup is left out', () {
      expect(
        _sides(
          r'+ *ser* :: to be \#1'
          '\n- 09:30 see #anthorum.ref-note("ana")[Ana] :: a _friend_\n'
          'snake_case_name :: a name',
        ),
        [
          ('ser', 'to be #1'),
          ('see Ana', 'a friend'),
          ('snake_case_name', 'a name'),
        ],
      );
    });

    test('the header, code, comments and half cards are not cards', () {
      expect(
        _sides(
          '```cpp\na :: b\n```\n// c :: d\nstd::vector\ne ::\n:: f\n'
          '#table(\n  [g :: h],\n)\ni :: j',
        ),
        [('i', 'j')],
      );
    });

    test('a comment is not read out, an escaped underscore is', () {
      expect(_sides('a :: b // check this\n/* c :: d\ne :: f */\n'), [
        ('a', 'b'),
      ]);
      expect(_sides(r'snake\_case :: name\_style'), [
        ('snake_case', 'name_style'),
      ]);
    });

    test('a corrected back keeps the card; the same front counts once', () {
      List<Flashcard> cards(String body) =>
          flashcardsIn(_page(), _source(body));
      expect(
        cards('gato :: dog').single.id,
        cards('Text\n\n- gato :: cat').single.id,
      );
      expect(cards('gato :: cat\ngato :: tomcat').single.back, 'cat');
    });
  });

  test('only pages with the tag are read', () async {
    final dir = await Directory.systemTemp.createTemp('flashcards');
    addTearDown(() => dir.delete(recursive: true));
    final storage = LocalVaultStorage(dir);
    await storage.createDirectory('notes');
    await storage.writeText('notes/words.typ', _source('a :: b'));
    await storage.writeText('notes/other.typ', _source('c :: d'));
    final cards = await loadFlashcards(storage, [
      _page(),
      _page(id: 'other', tags: const []),
      _page(id: 'gone'),
    ]);
    expect(cards.map((c) => c.front), ['a']);
  });

  group('schedule', () {
    final monday = DateTime(2026, 12, 21, 20);
    DateTime day(int d) => DateTime.utc(2026, 12, d);
    FlashcardReview answer(String card, FlashcardAnswer answer, DateTime now) =>
        FlashcardReview.now(card, answer, now);

    test('each remembered answer moves the card further away', () {
      final schedule = FlashcardSchedule(const []);
      expect(schedule.isNew('a'), isTrue);
      expect(schedule.due('a'), isNull);
      var now = monday;
      var last = 0;
      for (var i = 0; i < 5; i++) {
        final expected = schedule.dueAfter('a', FlashcardAnswer.knew, now);
        schedule.add(answer('a', FlashcardAnswer.knew, now));
        final due = schedule.due('a')!;
        expect(due, expected);
        final days = due
            .difference(DateTime.utc(now.year, now.month, now.day))
            .inDays;
        expect(days, greaterThan(last));
        last = days;
        now = DateTime(due.year, due.month, due.day, 8);
      }
      expect(last, greaterThan(60));
    });

    test('a forgotten card is back the next day, and grows slower', () {
      final schedule = FlashcardSchedule([
        answer('a', FlashcardAnswer.knew, monday),
        answer('b', FlashcardAnswer.forgot, monday),
        answer(
          'b',
          FlashcardAnswer.knew,
          monday.add(const Duration(minutes: 5)),
        ),
      ]);
      expect(schedule.due('b'), day(22));
      expect(schedule.due('a')!.isAfter(day(22)), isTrue);
    });

    test('evening and morning are two days', () {
      final late = FlashcardSchedule([
        answer('a', FlashcardAnswer.forgot, monday),
        answer('a', FlashcardAnswer.knew, DateTime(2026, 12, 22, 8)),
      ]);
      final fullDay = FlashcardSchedule([
        answer('a', FlashcardAnswer.forgot, monday),
        answer('a', FlashcardAnswer.knew, DateTime(2026, 12, 22, 23)),
      ]);
      expect(late.due('a'), fullDay.due('a'));
    });

    test('an answer can be taken back', () {
      final once = answer('a', FlashcardAnswer.knew, monday);
      final schedule = FlashcardSchedule([once]);
      final before = schedule.due('a');
      final later = monday.add(const Duration(days: 4));
      schedule
        ..add(answer('a', FlashcardAnswer.forgot, later))
        ..add(
          answer(
            'a',
            FlashcardAnswer.undo,
            later.add(const Duration(seconds: 1)),
          ),
        );
      expect(schedule.due('a'), before);
      schedule.add(
        answer(
          'a',
          FlashcardAnswer.undo,
          later.add(const Duration(seconds: 2)),
        ),
      );
      expect(schedule.isNew('a'), isTrue);
    });

    test('due cards come first, then new ones up to the daily number', () {
      final cards = flashcardsIn(
        _page(),
        _source([for (var i = 0; i < 40; i++) 'w$i :: x'].join('\n')),
      );
      final schedule = FlashcardSchedule([
        answer(_id('w30'), FlashcardAnswer.forgot, monday),
        answer(_id('w31'), FlashcardAnswer.knew, monday),
      ]);
      final tuesday = DateTime(2026, 12, 22, 8);
      final queue = schedule.queue(cards, tuesday);
      expect(queue.first.front, 'w30');
      expect(queue.map((c) => c.front), isNot(contains('w31')));
      expect(queue, hasLength(1 + newFlashcardsPerDay));

      schedule.add(answer(queue[1].id, FlashcardAnswer.knew, tuesday));
      expect(schedule.queue(cards, tuesday), hasLength(newFlashcardsPerDay));
    });
  });

  test(
    'a damaged log and a second copy of it lose and double nothing',
    () async {
      final dir = await Directory.systemTemp.createTemp('flashcards-');
      addTearDown(() => dir.delete(recursive: true));
      final storage = LocalVaultStorage(dir);
      FlashcardReview answer(int day) => FlashcardReview.now(
        _id('bom dia'),
        FlashcardAnswer.knew,
        DateTime(2026, 12, day, 9),
      );
      await saveFlashcardReview(storage, 'phone', answer(24));
      // The app was closed while writing.
      final log = File('${dir.path}/$flashcardsDir/phone.jsonl');
      await log.writeAsString('{"at":"2026-12', mode: FileMode.append);
      await saveFlashcardReview(storage, 'phone', answer(25));
      await log.copy('${dir.path}/$flashcardsDir/phone (conflict).jsonl');
      await File(
        '${dir.path}/$flashcardsDir/old.jsonl',
      ).writeAsBytes([0xff, 0xfe, 10]);
      expect(
        [for (final r in await loadFlashcardReviews(storage)) r.day.day],
        [24, 25],
      );
    },
  );

  test('answers of all devices make one schedule', () async {
    final dir = await Directory.systemTemp.createTemp('flashcards');
    addTearDown(() => dir.delete(recursive: true));
    final storage = LocalVaultStorage(dir);
    expect(await loadFlashcardReviews(storage), isEmpty);
    final monday = DateTime(2026, 12, 21, 9);
    await saveFlashcardReview(
      storage,
      'phone',
      FlashcardReview.now('a', FlashcardAnswer.knew, monday),
    );
    await saveFlashcardReview(
      storage,
      'mac',
      FlashcardReview.now(
        'a',
        FlashcardAnswer.forgot,
        monday.add(const Duration(days: 3)),
      ),
    );
    await storage.appendBytes('$flashcardsDir/mac.jsonl', '{"at":'.codeUnits);
    final reviews = await loadFlashcardReviews(storage);
    expect(reviews, hasLength(2));
    expect(FlashcardSchedule(reviews).due('a'), DateTime.utc(2026, 12, 25));
  });
}
