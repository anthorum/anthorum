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
  });

  final Map<TodaySection, int> counts;
  final ValueChanged<TodaySection> onOpen;
  final String? agendaNext;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sections = TodaySection.values.where((section) {
      final count = counts[section] ?? 0;
      return count > 0 ||
          (section == TodaySection.agenda && count == 0 && agendaNext != null);
    }).toList();

    return AnimatedSize(
      key: const ValueKey('today-dock'),
      duration: kMotionDock,
      alignment: Alignment.bottomCenter,
      child: sections.isEmpty
          ? const SizedBox.shrink()
          : SizedBox(
              height: kMinTapTarget,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: kSpace8),
                child: Row(
                  children: [
                    for (final section in sections)
                      Flexible(
                        child: InkWell(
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
                                // The tap areas stay edge to edge; the pills
                                // keep a gap.
                                margin: const EdgeInsets.only(right: kSpace4),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: kSpace8,
                                ),
                                decoration: BoxDecoration(
                                  color:
                                      theme.colorScheme.surfaceContainerHighest,
                                  borderRadius: BorderRadius.circular(
                                    kRadiusMedium,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        section == TodaySection.agenda &&
                                                (counts[section] ?? 0) == 0
                                            ? agendaNext!
                                            : switch (section) {
                                                TodaySection.agenda =>
                                                  'Schedule',
                                                TodaySection.reading =>
                                                  'Reading',
                                                TodaySection.incoming =>
                                                  'Incoming',
                                                TodaySection.refs => 'Refs',
                                              },
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.labelMedium,
                                      ),
                                    ),
                                    if ((counts[section] ?? 0) > 0) ...[
                                      const SizedBox(width: kSpace4),
                                      Text(
                                        '${counts[section]}',
                                        style: theme.textTheme.labelMedium,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
    );
  }
}
