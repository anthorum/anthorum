import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/ds/app_sheet.dart' show kSheetMaxWidth;

// Surface: moreFlashcards
// Frame: flashcards_question, flashcards_answer, flashcards_done
// Frame: flashcards_empty
/// More > Flashcards (ID.41): today's cards one by one. The front is shown,
/// then the back, then the person says whether they knew it; a forgotten card
/// comes again before the round ends.
class FlashcardsScreen extends StatefulWidget {
  const FlashcardsScreen({
    super.key,
    required this.storage,
    required this.notes,
    required this.device,
    required this.onOpenPage,
    this.clock = DateTime.now,
  });

  final VaultStorage storage;
  final Iterable<NoteRef> notes;

  /// Names this device's own answer log.
  final String device;

  /// Opens the page a card is written on.
  final ValueChanged<String> onOpenPage;
  final DateTime Function() clock;

  @override
  State<FlashcardsScreen> createState() => _FlashcardsScreenState();
}

class _FlashcardsScreenState extends State<FlashcardsScreen> {
  List<Flashcard> _cards = const [];
  FlashcardSchedule? _schedule;
  ({String title, String hint, Object cause})? _problem;

  /// What is left of the round; the first card is on screen.
  List<Flashcard> _queue = const [];
  bool _answerShown = false;

  /// The round before each answer, for Undo.
  final _past = <List<Flashcard>>[];

  /// Answers are saved one after the other, behind the next card.
  Future<void> _saves = Future.value();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _schedule = null;
      _problem = null;
      _answerShown = false;
      _past.clear();
    });
    try {
      await _saves;
      final cards = await loadFlashcards(widget.storage, widget.notes);
      final schedule = FlashcardSchedule(
        await loadFlashcardReviews(widget.storage),
      );
      if (!mounted) return;
      setState(() {
        _cards = cards;
        _schedule = schedule;
        _queue = schedule.queue(cards, widget.clock());
      });
    } catch (error) {
      _fail(
        'Could not read the flashcards',
        'Check that the vault is available, then try again.',
        error,
      );
    }
  }

  void _fail(String title, String hint, Object cause) {
    if (!mounted) return;
    setState(() => _problem = (title: title, hint: hint, cause: cause));
  }

  void _record(FlashcardAnswer answer, Flashcard card) {
    final review = FlashcardReview.now(card.id, answer, widget.clock());
    _schedule!.add(review);
    _saves = _saves.then((_) async {
      try {
        await saveFlashcardReview(widget.storage, widget.device, review);
      } catch (error) {
        _fail(
          'Could not save the answer',
          'This vault may be read only or not available. Answers before this '
              'one are kept.',
          error,
        );
      }
    });
  }

  void _answer(FlashcardAnswer answer) {
    final card = _queue.first;
    setState(() {
      _record(answer, card);
      _past.add(_queue);
      _queue = [..._queue.skip(1), if (answer == FlashcardAnswer.forgot) card];
      _answerShown = false;
    });
  }

  void _undo() => setState(() {
    _queue = _past.removeLast();
    _record(FlashcardAnswer.undo, _queue.first);
    _answerShown = true;
  });

  @override
  Widget build(BuildContext context) {
    final asking = _problem == null && _schedule != null && _queue.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: Text(asking ? 'Flashcards · ${_queue.length}' : 'Flashcards'),
        actions: [
          if (_problem == null && _past.isNotEmpty)
            IconButton(
              tooltip: 'Undo last answer',
              icon: const Icon(Icons.undo),
              onPressed: _undo,
            ),
          if (asking)
            IconButton(
              tooltip: 'Open page',
              icon: const Icon(AppIcons.edit),
              onPressed: () => widget.onOpenPage(_queue.first.path),
            ),
        ],
      ),
      // A held Space or Enter is one press: its repeats would mark every card
      // left as known.
      body: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (_, event) => event is KeyRepeatEvent && _goes(event)
            ? KeyEventResult.handled
            : KeyEventResult.ignored,
        child: SafeArea(child: _body(context)),
      ),
    );
  }

  static bool _goes(KeyEvent event) => const [
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
  ].contains(event.logicalKey);

  Widget _body(BuildContext context) {
    if (_problem case final problem?) {
      return AppEmptyState.error(
        title: problem.title,
        hint: problem.hint,
        details: '${problem.cause}',
        primaryAction: FilledButton(
          onPressed: _load,
          child: const Text('Retry'),
        ),
      );
    }
    final schedule = _schedule;
    if (schedule == null || _cards.isEmpty) {
      return AppEmptyState(
        icon: AppIcons.flashcards,
        loading: schedule == null,
        title: schedule == null ? 'Reading the cards' : 'No flashcards yet',
        hint:
            'Give a page the tag flashcards and write lines like '
            '“obrigado :: thank you”.',
      );
    }
    if (_queue.isEmpty) {
      return AppEmptyState(
        icon: AppIcons.flashcards,
        title: 'Done for today',
        hint: _nextRound(schedule),
      );
    }
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kSheetMaxWidth),
        child: Column(
          children: [
            Expanded(child: _card(context, _queue.first)),
            Padding(
              padding: const EdgeInsets.all(kSpace16),
              child: _answerShown
                  ? _answers(context, schedule, _queue.first)
                  : SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        key: const ValueKey('flashcard-show'),
                        // Space or Enter goes through the cards.
                        autofocus: true,
                        onPressed: () => setState(() => _answerShown = true),
                        child: const Text('Show answer'),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card(BuildContext context, Flashcard card) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(kSpace24),
        child: Column(
          children: [
            Text(
              card.pageTitle,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: kSpace16),
            Text(
              card.front,
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineSmall,
            ),
            if (_answerShown) ...[
              const Divider(height: kSpace24 * 2),
              Semantics(
                liveRegion: true,
                child: Text(
                  card.back,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Each answer under the day the card would come back.
  Widget _answers(
    BuildContext context,
    FlashcardSchedule schedule,
    Flashcard card,
  ) {
    final theme = Theme.of(context);
    final now = widget.clock();
    final days = schedule
        .dueAfter(card.id, FlashcardAnswer.knew, now)
        .difference(DateTime.utc(now.year, now.month, now.day))
        .inDays;
    Widget choice(String when, Widget button) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            when,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: kSpace4),
          button,
        ],
      ),
    );
    return Row(
      children: [
        choice(
          'Again today',
          OutlinedButton(
            onPressed: () => _answer(FlashcardAnswer.forgot),
            child: const Text('Forgot'),
          ),
        ),
        const SizedBox(width: kSpace16),
        choice(
          days <= 1 ? 'Tomorrow' : 'In $days days',
          FilledButton(
            key: const ValueKey('flashcard-knew'),
            autofocus: true,
            onPressed: () => _answer(FlashcardAnswer.knew),
            child: const Text('Knew it'),
          ),
        ),
      ],
    );
  }

  String _nextRound(FlashcardSchedule schedule) {
    final now = widget.clock();
    final tomorrow = DateTime.utc(now.year, now.month, now.day + 1);
    // A new card left over waits for tomorrow's share.
    final next = _cards
        .map((card) => schedule.due(card.id) ?? tomorrow)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    return next.isAfter(tomorrow)
        ? 'The next cards come on ${dayMonth(next)}.'
        : 'The next cards come tomorrow.';
  }
}
