import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:anthorum_core/anthorum_core.dart'
    show
        UsageCount,
        YearRecap,
        habitDay,
        longPageWords,
        scrolledAs,
        wayToMoon,
        wordsAsBook;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'habit_chart.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/desktop.dart';

/// Counts the year; [onProgress] gets the pages read so far and all of them.
typedef YearCounter =
    Future<({YearRecap recap, UsageCount usage})> Function(
      void Function(int done, int total) onProgress,
    );

/// Gives the finished picture to the person: a save dialog on a computer, the
/// share sheet on a phone. False when they changed their mind.
/// [origin] is where the share sheet points to; an iPad needs it.
typedef PictureSharer =
    Future<bool> Function(Uint8List png, String name, Rect? origin);

final _number = NumberFormat.decimalPattern('en');

// Surface: moreYear
// Frame: year_recap
/// More > Your year: the year in numbers, counted on this device when the page
/// opens, and one picture of them to share. Nothing is sent anywhere.
class YearRecapPage extends StatefulWidget {
  const YearRecapPage({
    super.key,
    required this.year,
    required this.count,
    this.share = sharePicture,
    this.today,
  });

  final int year;
  final YearCounter count;
  final PictureSharer share;

  /// Fixes "today" in tests.
  final DateTime? today;

  static Future<bool> sharePicture(
    Uint8List png,
    String name,
    Rect? origin,
  ) async {
    if (isDesktopPlatform) {
      return await FilePicker.saveFile(
            fileName: name,
            bytes: png,
            allowedExtensions: ['png'],
            type: FileType.custom,
          ) !=
          null;
    }
    final result = await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(png, mimeType: 'image/png', name: name)],
        fileNameOverrides: [name],
        sharePositionOrigin: origin,
      ),
    );
    return result.status != ShareResultStatus.dismissed;
  }

  @override
  State<YearRecapPage> createState() => _YearRecapPageState();
}

class _YearRecapPageState extends State<YearRecapPage> {
  final _picture = GlobalKey();
  final _shareButton = GlobalKey();
  ({YearRecap recap, UsageCount usage})? _counted;
  Object? _error;
  int _done = 0, _total = 0;
  bool _sharing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_count());
  }

  Future<void> _count() async {
    setState(() => _error = null);
    try {
      final counted = await widget.count((done, total) {
        if (!mounted) return;
        setState(() {
          _done = done;
          _total = total;
        });
      });
      if (mounted) setState(() => _counted = counted);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  Future<void> _share() async {
    setState(() => _sharing = true);
    final button = _shareButton.currentContext?.findRenderObject();
    final origin = button is RenderBox
        ? button.localToGlobal(Offset.zero) & button.size
        : null;
    try {
      final boundary =
          _picture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 3);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      await widget.share(
        data!.buffer.asUint8List(),
        'my-${widget.year}-in-anthorum.png',
        origin,
      );
    } catch (error, stack) {
      if (mounted) {
        final messenger = ScaffoldMessenger.of(context);
        showError(messenger, 'share the picture', error, stack: stack);
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('Your ${widget.year}')),
    body: SafeArea(child: _body(context)),
  );

  Widget _body(BuildContext context) {
    if (_error case final error?) {
      return AppEmptyState.error(
        title: 'Could not count your year',
        hint: 'Your pages are unchanged. Try again.',
        details: '$error',
        primaryAction: FilledButton(
          onPressed: () => unawaited(_count()),
          child: const Text('Try again'),
        ),
      );
    }
    final counted = _counted;
    if (counted == null) {
      return AppEmptyState(
        icon: Icons.auto_awesome_outlined,
        title: _total == 0
            ? 'Counting your year'
            : 'Counting your year: $_done of $_total pages',
        hint: 'It happens on this device. Nothing is sent.',
        loading: true,
      );
    }
    final (:recap, :usage) = counted;
    if (recap.isEmpty) {
      return AppEmptyState(
        icon: Icons.auto_awesome_outlined,
        title: 'Nothing from ${widget.year} yet',
        hint: 'Write in your journal, and your year grows here.',
      );
    }
    final today = habitDay(widget.today ?? DateTime.now());
    final end = DateTime.utc(recap.year, 12, 31);
    final last = today.isBefore(end) ? today : end;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(kSpace16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: kSpace12,
            children: [
              if (recap.words > 0) ...[
                _words(recap),
                _days(context, recap, last),
                _months(context, recap),
              ],
              _Figures(recap: recap, letters: usage.letters),
              if (usage.since case final since?) _device(usage, since),
              _RecapPicture(boundary: _picture, recap: recap, last: last),
              FilledButton.icon(
                key: _shareButton,
                onPressed: _sharing ? null : () => unawaited(_share()),
                icon: const Icon(Icons.ios_share),
                label: const Text('Share this picture'),
              ),
              Text(
                'Counted on this device from your own pages. The picture has '
                'numbers only, and nobody sees it until you share it.'
                '${_leftOut(recap.longPages)}',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _words(YearRecap recap) {
    final book = wordsAsBook(recap.words);
    return _Card(
      strong: true,
      number: _number.format(recap.words),
      label: recap.words == 1 ? 'word written' : 'words written',
      note: book.isEmpty ? null : 'As long as $book',
    );
  }

  Widget _days(BuildContext context, YearRecap recap, DateTime last) => _Card(
    number: _number.format(recap.days.length),
    label: recap.days.length == 1 ? 'day with a page' : 'days with a page',
    note: 'Longest run: ${_count1(recap.longestStreak, 'day')} in a row',
    child: _YearChart(days: recap.days, last: last),
  );

  Widget _months(BuildContext context, YearRecap recap) {
    final months = recap.wordsByMonth;
    final best = months.indexOf(months.reduce(math.max));
    final (:day, :words) = recap.busiestDay!;
    return _Card(
      number: monthName(best + 1),
      label: 'your fullest month',
      note:
          'Fullest day: ${humanDate(day, now: day)}, '
          '${_count1(words, 'word')}',
      child: _MonthBars(months: months, best: best),
    );
  }

  Widget _device(UsageCount usage, String since) {
    final length = scrolledAs(usage.metres);
    return _Card(
      number: _distance(usage.metres),
      label: 'scrolled',
      note: [
        if (length.isNotEmpty) length,
        '${wayToMoon(usage.metres)} of the way to the Moon',
        'Letters and scrolling count on this device, since '
            '${humanDate(DateTime.parse(since), now: DateTime.parse(since))}',
      ].join('\n'),
    );
  }
}

/// Why a very long page is missing from the words, or nothing.
String _leftOut(int pages) => pages == 0
    ? ''
    : ' ${_count1(pages, 'page')} with more than '
          '${_number.format(longPageWords)} words '
          '${pages == 1 ? 'is' : 'are'} left out: that much is usually '
          'pasted or made by a program.';

String _count1(int n, String one) =>
    '${_number.format(n)} ${n == 1 ? one : '${one}s'}';

String _distance(double metres) => metres < 1000
    ? '${metres.round()} m'
    : '${_number.format((metres / 100).round() / 10)} km';

/// One number with what it counts, and what makes it easier to picture.
class _Card extends StatelessWidget {
  const _Card({
    required this.number,
    required this.label,
    this.note,
    this.child,
    this.strong = false,
  });

  final String number, label;
  final String? note;
  final Widget? child;

  /// The first card, in the app's colour.
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final big = theme.textTheme.displayMedium!;
    final text = strong ? scheme.onPrimaryContainer : scheme.onSurface;
    final muted = strong ? scheme.onPrimaryContainer : scheme.onSurfaceVariant;
    return Material(
      color: strong ? scheme.primaryContainer : scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(kRadiusLarge),
      child: Padding(
        padding: const EdgeInsets.all(kSpace16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // One line high also when a long number is drawn smaller, so two
            // cards in a row keep their names level.
            SizedBox(
              height: MediaQuery.textScalerOf(
                context,
              ).scale(big.fontSize! * big.height!),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.bottomStart,
                child: Text(number, style: big.copyWith(color: text)),
              ),
            ),
            Text(
              label,
              style: theme.textTheme.titleMedium?.copyWith(color: text),
            ),
            if (note case final note?) ...[
              const SizedBox(height: kSpace4),
              Text(
                note,
                style: theme.textTheme.bodyMedium?.copyWith(color: muted),
              ),
            ],
            if (child case final child?) ...[
              const SizedBox(height: kSpace16),
              child,
            ],
          ],
        ),
      ),
    );
  }
}

/// The smaller numbers, two in a row; a zero is left out.
class _Figures extends StatelessWidget {
  const _Figures({required this.recap, required this.letters});

  final YearRecap recap;
  final int letters;

  @override
  Widget build(BuildContext context) {
    final figures = [
      ..._figures(recap),
      if (letters > 0)
        (
          _number.format(letters),
          letters == 1 ? 'letter typed' : 'letters typed',
        ),
    ];
    return Column(
      spacing: kSpace12,
      children: [
        for (var i = 0; i < figures.length; i += 2)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: kSpace12,
              children: [
                for (final (number, label) in figures.skip(i).take(2))
                  Expanded(
                    child: _Card(number: number, label: label),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The small numbers of a recap with their names, the zeros left out.
List<(String, String)> _figures(YearRecap recap) => [
  for (final (n, one, many) in [
    (recap.tasksDone, 'task done', 'tasks done'),
    (recap.people, 'person mentioned', 'people mentioned'),
    (recap.pictures, 'picture added', 'pictures added'),
    (recap.articles, 'article saved', 'articles saved'),
    (recap.recordings, 'recording', 'recordings'),
  ])
    if (n > 0) (_number.format(n), n == 1 ? one : many),
];

/// The habits' year of days, for the days with a note.
class _YearChart extends StatelessWidget {
  const _YearChart({required this.days, required this.last});

  final Set<DateTime> days;
  final DateTime last;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ExcludeSemantics(
      child: LayoutBuilder(
        builder: (context, constraints) => CustomPaint(
          size: Size(
            constraints.maxWidth,
            HabitYearPainter.labelHeight +
                7 * HabitYearPainter.step(constraints.maxWidth),
          ),
          painter: HabitYearPainter(
            days: days,
            today: last,
            done: scheme.primary,
            open: scheme.surfaceContainerHighest,
            months: [for (var m = 1; m <= 12; m++) monthName(m, short: true)],
            label: theme.textTheme.labelSmall!.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _MonthBars extends StatelessWidget {
  const _MonthBars({required this.months, required this.best});

  final List<int> months;
  final int best;

  static const _height = 72.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      label: [
        for (final (i, words) in months.indexed)
          '${monthName(i + 1)}: ${_count1(words, 'word')}',
      ].join(', '),
      child: ExcludeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: kSpace4,
          children: [
            for (final (i, words) in months.indexed)
              Expanded(
                child: Column(
                  spacing: kSpace4,
                  children: [
                    Container(
                      height: math.max(2, _height * words / months[best]),
                      decoration: BoxDecoration(
                        color: i == best
                            ? scheme.primary
                            : scheme.primaryContainer,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(kRadiusExtraSmall),
                        ),
                      ),
                    ),
                    Text(
                      monthName(i + 1)[0],
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// What gets shared, 1080 x 1350 pixels: numbers, never a name or a text.
class _RecapPicture extends StatelessWidget {
  const _RecapPicture({
    required this.boundary,
    required this.recap,
    required this.last,
  });

  final GlobalKey boundary;
  final YearRecap recap;
  final DateTime last;

  static const _size = Size(360, 450);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final on = scheme.onPrimaryContainer;
    // The picture has a fixed size: a long line gets smaller, never wraps.
    Widget line(String text, TextStyle? style) => FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(text, style: style?.copyWith(color: on)),
    );
    Widget figure(String number, String label, TextStyle? style) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [line(number, style), line(label, theme.textTheme.bodyMedium)],
    );
    final small = [
      if (recap.words > 0) ...[
        (_number.format(recap.days.length), 'days with a page'),
        (_number.format(recap.longestStreak), 'days in a row'),
      ],
      ..._figures(recap),
    ].take(4).toList();
    return Semantics(
      label: 'The picture to share',
      container: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(kRadiusLarge),
        child: FittedBox(
          child: RepaintBoundary(
            key: boundary,
            // The picture is the same for everyone, whatever text size the
            // device is set to.
            child: MediaQuery.withNoTextScaling(
              child: Container(
                width: _size.width,
                height: _size.height,
                color: scheme.primaryContainer,
                padding: const EdgeInsets.all(kSpace24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    line(
                      // A few days are a start, not a thin year.
                      recap.days.length < 14
                          ? 'My start in ${recap.year}'
                          : 'My ${recap.year} in pages',
                      theme.textTheme.titleLarge,
                    ),
                    const Spacer(),
                    if (recap.words > 0) ...[
                      figure(
                        _number.format(recap.words),
                        'words written',
                        theme.textTheme.displayLarge,
                      ),
                      const SizedBox(height: kSpace16),
                    ],
                    for (var i = 0; i < small.length; i += 2) ...[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final (number, label) in small.skip(i).take(2))
                            Expanded(
                              child: figure(
                                number,
                                label,
                                theme.textTheme.headlineMedium,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: kSpace12),
                    ],
                    if (recap.words > 0)
                      CustomPaint(
                        size: Size(
                          _size.width - 2 * kSpace24,
                          HabitYearPainter.labelHeight +
                              7 *
                                  HabitYearPainter.step(
                                    _size.width - 2 * kSpace24,
                                  ),
                        ),
                        painter: HabitYearPainter(
                          days: recap.days,
                          today: last,
                          done: on,
                          open: on.withValues(alpha: 0.16),
                          months: [
                            for (var m = 1; m <= 12; m++)
                              monthName(m, short: true),
                          ],
                          label: theme.textTheme.labelSmall!.copyWith(
                            color: on,
                          ),
                        ),
                      ),
                    const Spacer(),
                    line('Anthorum · anthorum.org', theme.textTheme.labelLarge),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
