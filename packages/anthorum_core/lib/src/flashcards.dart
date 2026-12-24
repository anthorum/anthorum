import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fsrs/fsrs.dart' as fsrs;

import 'enrich.dart' show enrichCodeLines, enrichPlainLine;
import 'models.dart';
import 'scanner.dart' show noteHeaderEnd;
import 'storage.dart';

/// Flashcards (ID.41): on a page tagged [flashcardTag], a line
/// `front :: back` is a card, and `front ::: back` is two, one each way.
/// The answers are an append-only log per device; the schedule is worked out
/// from all of them (docs/vault-format.md, Flashcards).
const flashcardTag = 'flashcards';

const flashcardsDir = '_system/flashcards';

/// New cards started per day, so a pack of 500 words does not come at once.
const newFlashcardsPerDay = 20;

class Flashcard {
  const Flashcard({
    required this.id,
    required this.front,
    required this.back,
    required this.path,
    required this.pageTitle,
  });

  /// Made from the page's id and the front: correcting the back, moving the
  /// line or renaming the page keeps the progress.
  final String id;
  final String front, back, path, pageTitle;
}

String _cardId(String pageId, String front) =>
    sha256.convert(utf8.encode('$pageId\n$front')).toString().substring(0, 16);

final _separator = RegExp(r'\s(:::?)\s');
final _lineComment = RegExp(r'\s//.*$');
final _spaces = RegExp(r'\s+');

/// A side as the person reads it: no emphasis marks, no escapes.
String _side(String text) => text
    .replaceAllMapped(
      RegExp(r'(?<![\\\w])([*_])(\S(?:.*?\S)?)\1(?!\w)'),
      (m) => m[2]!,
    )
    .replaceAllMapped(RegExp(r'\\([^A-Za-z0-9\s])'), (m) => m[1]!)
    .replaceAll(_spaces, ' ')
    .trim();

/// The cards of [note], in the order of its text. Lines of the header, of
/// code and of calls that span lines are not cards.
List<Flashcard> flashcardsIn(NoteRef note, String source) {
  final header = noteHeaderEnd(source) ?? 0;
  final code = enrichCodeLines(source);
  final cards = <String, Flashcard>{};
  void add(String front, String back) {
    final id = _cardId(note.id, front);
    cards.putIfAbsent(
      id,
      () => Flashcard(
        id: id,
        front: front,
        back: back,
        path: note.path,
        pageTitle: note.title,
      ),
    );
  }

  var offset = 0;
  var fenced = false;
  var comment = false;
  for (final (i, line) in source.split('\n').indexed) {
    final start = offset;
    offset += line.length + 1;
    if (start < header) continue;
    if (comment || (!fenced && line.trimLeft().startsWith('/*'))) {
      comment = !line.contains('*/');
      continue;
    }
    if ('```'.allMatches(line).length.isOdd) {
      fenced = !fenced;
      continue;
    }
    if (fenced || code.contains(i + 1) || line.trimLeft().startsWith('//')) {
      continue;
    }
    final text = enrichPlainLine(
      line,
    ).replaceFirst(RegExp(r'^=+\s+'), '').replaceFirst(_lineComment, '');
    final mark = _separator.firstMatch(text);
    if (mark == null) continue;
    final front = _side(text.substring(0, mark.start));
    final back = _side(text.substring(mark.end));
    if (front.isEmpty || back.isEmpty) continue;
    add(front, back);
    if (mark[1] == ':::') add(back, front);
  }
  return cards.values.toList();
}

/// Every card of the vault: reads only the [notes] that carry the tag.
Future<List<Flashcard>> loadFlashcards(
  VaultStorage storage,
  Iterable<NoteRef> notes,
) async => [
  for (final note in notes)
    if (note.tags.contains(flashcardTag) && await storage.exists(note.path))
      ...flashcardsIn(note, await storage.readText(note.path)),
];

enum FlashcardAnswer {
  /// Takes back the card's answer before this one.
  undo(0),
  forgot(1),
  knew(3);

  const FlashcardAnswer(this.code);

  /// The number in the log: FSRS counts 1 again, 2 hard, 3 good, 4 easy.
  final int code;
}

class FlashcardReview {
  const FlashcardReview({
    required this.at,
    required this.day,
    required this.card,
    required this.rating,
  });

  factory FlashcardReview.now(
    String card,
    FlashcardAnswer answer,
    DateTime now,
  ) => FlashcardReview(
    at: now.toUtc(),
    day: DateTime.utc(now.year, now.month, now.day),
    card: card,
    rating: answer.code,
  );

  /// When it was answered, and the calendar day there. Days are written down
  /// so that a device in another time zone works out the same schedule.
  final DateTime at, day;
  final String card;
  final int rating;

  String toLine() => jsonEncode({
    'at': at.toIso8601String(),
    'day': day.toIso8601String().substring(0, 10),
    'card': card,
    'rating': rating,
  });

  /// Null for a line that is not a review, such as a half-written one. An
  /// answer added right behind a half-written one still counts.
  static FlashcardReview? tryLine(String line) {
    try {
      final json = jsonDecode(line.substring(line.lastIndexOf('{'))) as Map;
      final day = DateTime.parse(json['day'] as String);
      final rating = json['rating'] as int;
      if (rating < 0 || rating > 4) return null;
      return FlashcardReview(
        at: DateTime.parse(json['at'] as String).toUtc(),
        day: DateTime.utc(day.year, day.month, day.day),
        card: json['card'] as String,
        rating: rating,
      );
    } catch (_) {
      return null;
    }
  }
}

/// The answers given on every device. A sync can leave a second copy of a log:
/// the same line counts once. A damaged log gives what can be read.
Future<List<FlashcardReview>> loadFlashcardReviews(VaultStorage storage) async {
  if (!await storage.exists(flashcardsDir)) return [];
  final lines = {
    for (final file in await storage.list(path: flashcardsDir))
      if (!file.isDirectory && file.path.endsWith('.jsonl'))
        ...const LineSplitter().convert(
          utf8.decode(await storage.readBytes(file.path), allowMalformed: true),
        ),
  };
  return [for (final line in lines) ?FlashcardReview.tryLine(line)];
}

/// Adds [review] to this device's own log, so two devices never write the
/// same file.
Future<void> saveFlashcardReview(
  VaultStorage storage,
  String device,
  FlashcardReview review,
) async {
  await storage.createDirectory(flashcardsDir);
  await storage.appendBytes(
    '$flashcardsDir/$device.jsonl',
    utf8.encode('${review.toLine()}\n'),
  );
}

/// When each card comes back, by FSRS (the open scheduler Anki uses too).
/// It counts in whole days and adds no random days, so every device gets the
/// same dates from the same answers.
class FlashcardSchedule {
  FlashcardSchedule(Iterable<FlashcardReview> reviews) {
    // List.sort is not stable; the index keeps answers of one moment in order.
    final ordered = reviews.indexed.toList()
      ..sort((a, b) {
        final byTime = a.$2.at.compareTo(b.$2.at);
        return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
      });
    for (final (_, review) in ordered) {
      add(review);
    }
  }

  static final _scheduler = fsrs.Scheduler(
    learningSteps: const [],
    relearningSteps: const [],
    enableFuzzing: false,
  );

  /// Each card's answers that still count.
  final _reviews = <String, List<FlashcardReview>>{};
  final _states = <String, fsrs.Card>{};

  /// Adds an answer given after all the others.
  void add(FlashcardReview review) {
    final kept = _reviews[review.card] ??= [];
    if (review.rating != FlashcardAnswer.undo.code) {
      kept.add(review);
      _states[review.card] = _next(_states[review.card], review);
      return;
    }
    if (kept.isNotEmpty) kept.removeLast();
    _states.remove(review.card);
    for (final earlier in kept) {
      _states[review.card] = _next(_states[review.card], earlier);
    }
  }

  static fsrs.Card _next(fsrs.Card? state, FlashcardReview review) {
    // A device whose clock or time zone is behind never goes back in time.
    final last = state?.lastReview;
    final day = last != null && review.day.isBefore(last) ? last : review.day;
    return _scheduler
        .reviewCard(
          state ?? fsrs.Card(cardId: 0),
          fsrs.Rating.fromValue(review.rating),
          reviewDateTime: day,
        )
        .card;
  }

  bool isNew(String card) => !_states.containsKey(card);

  /// The day [card] comes back (midnight UTC of that calendar day), or null
  /// for a card never answered.
  DateTime? due(String card) => _states[card]?.due;

  /// The day [card] would come back after [answer] on the day of [now].
  DateTime dueAfter(String card, FlashcardAnswer answer, DateTime now) =>
      _next(_states[card], FlashcardReview.now(card, answer, now)).due;

  /// What to go through on the day of [now]: cards that are due, the longest
  /// waiting first, then new ones up to [newFlashcardsPerDay] a day.
  List<Flashcard> queue(Iterable<Flashcard> cards, DateTime now) {
    final today = DateTime.utc(now.year, now.month, now.day);
    final due = <Flashcard>[];
    final fresh = <Flashcard>[];
    for (final card in cards) {
      final day = this.due(card.id);
      if (day == null) {
        fresh.add(card);
      } else if (!day.isAfter(today)) {
        due.add(card);
      }
    }
    // The id is a hash: cards of one day come mixed, not in the page's order.
    due.sort((a, b) {
      final byDay = this.due(a.id)!.compareTo(this.due(b.id)!);
      return byDay != 0 ? byDay : a.id.compareTo(b.id);
    });
    final started = _reviews.values
        .where((r) => r.isNotEmpty && r.first.day == today)
        .length;
    final room = (newFlashcardsPerDay - started).clamp(0, fresh.length);
    return [...due, ...fresh.take(room)];
  }
}
