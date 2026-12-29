import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/constants.dart';

enum TodaySection { agenda, reading, incoming, refs }

/// A compact row of shortcuts to today's sections.
class TodayDock extends StatelessWidget {
  const TodayDock({
    super.key,
    required this.counts,
    required this.onOpen,
    this.agendaNext,
    this.incomingFirst = false,
  });

  final Map<TodaySection, int> counts;
  final ValueChanged<TodaySection> onOpen;
  final String? agendaNext;

  /// On the first screen the questions come first and in words: a newcomer
  /// never opens More, where the number is.
  final bool incomingFirst;

  String _label(TodaySection section, int count) => switch (section) {
    TodaySection.agenda => count == 0 ? agendaNext! : 'Schedule',
    TodaySection.reading => 'Reading',
    TodaySection.incoming when incomingFirst =>
      count == 1 ? '1 question in Incoming' : '$count questions in Incoming',
    TodaySection.incoming => 'Incoming',
    TodaySection.refs => 'Refs',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sections = TodaySection.values.where((section) {
      final count = counts[section] ?? 0;
      return count > 0 ||
          (section == TodaySection.agenda && count == 0 && agendaNext != null);
    }).toList();
    if (incomingFirst && sections.remove(TodaySection.incoming)) {
      sections.insert(0, TodaySection.incoming);
    }

    Widget pill(TodaySection section) {
      final count = counts[section] ?? 0;
      final asks = incomingFirst && section == TodaySection.incoming;
      final style = theme.textTheme.labelMedium?.copyWith(
        color: asks ? theme.colorScheme.onPrimaryContainer : null,
      );
      return InkWell(
        key: ValueKey('today-dock-${section.name}'),
        onTap: () => onOpen(section),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: kMinTapTarget,
            minHeight: kMinTapTarget,
          ),
          child: Center(
            widthFactor: 1,
            child: Container(
              height: kMinTapTarget - kSpace8 - kSpace8,
              // The tap areas stay edge to edge; the pills keep a gap.
              margin: const EdgeInsets.only(right: kSpace4),
              padding: const EdgeInsets.symmetric(horizontal: kSpace8),
              decoration: BoxDecoration(
                color: asks
                    ? theme.colorScheme.primaryContainer
                    : theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(kRadiusMedium),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_label(section, count), maxLines: 1, style: style),
                  if (count > 0 && !asks) ...[
                    const SizedBox(width: kSpace4),
                    Text('$count', style: style),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    return AnimatedSize(
      key: const ValueKey('today-dock'),
      duration: kMotionDock,
      alignment: Alignment.bottomCenter,
      child: sections.isEmpty
          ? const SizedBox.shrink()
          : SizedBox(
              height: kMinTapTarget,
              width: double.infinity,
              // Four pills or large letters are wider than a phone.
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: kSpace8),
                child: Row(children: [for (final s in sections) pill(s)]),
              ),
            ),
    );
  }
}
