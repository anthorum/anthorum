import 'package:anthorum_core/anthorum_core.dart' show AgentFact, WaitingFact;
import 'package:anthorum_ui/date_format.dart' show dayMonthYear;
import 'package:anthorum_ui/ds/constants.dart';
import 'package:material_ui/material_ui.dart';

import 'heal_look.dart';

/// Where a decision comes from, in one sentence:
/// `From you, 28 Dec 2026. Written down by claude-code.`
String factOrigin(AgentFact fact) {
  // Agents write the person as "owner" or "user".
  final source = (fact.source ?? '')
      .replaceFirst(
        RegExp(r'^(?:the\s+)?(?:owner|user)\b', caseSensitive: false),
        'you',
      )
      .replaceFirst(RegExp(r'[.\s]+$'), '');
  final at = fact.recordedAt?.toLocal();
  final day = at == null || RegExp(r'\b\d{4}\b').hasMatch(source)
      ? null
      : dayMonthYear(at);
  final from = [if (source.isNotEmpty) source, ?day].join(', ');
  final by = switch (fact.agent) {
    null || 'user' => 'you',
    final agent => agent,
  };
  return [
    if (from.isNotEmpty) 'From $from',
    'Written down by $by',
    '',
  ].join('. ').trimRight();
}

/// When [fact] holds (GF.4b), for people: `Holds from 2026-12-01.`
String? factValidity(AgentFact fact) =>
    switch ((fact.validFrom, fact.validUntil)) {
      (final from?, final until?) => 'Holds from $from until $until.',
      (final from?, null) => 'Holds from $from.',
      (null, final until?) => 'Holds until $until.',
      (null, null) => null,
    };

/// The files that [fact] is about: `About tool/a.py in market and 1 more.`
String? factAbout(AgentFact fact) {
  final files = [
    for (final cite in fact.cites)
      if (!cite.isNote) '${cite.path} in ${cite.repo!.split('/').last}',
  ];
  if (files.isEmpty) return null;
  final more = files.length - 1;
  return 'About ${files.first}${more == 0 ? '' : ' and $more more'}.';
}

/// One agent memory decision waiting in Incoming (ADR 0009, AMS.5): what was
/// decided and why, the person's own words it comes from, and what each
/// answer does. Both answers write the same human decision row as
/// `anthorum facts accept|retract`.
///
/// For a decision held back by a correction they read "Still holds" and
/// "Drop"; without a text to rest on it can only be dropped.
class FactDecisionTile extends StatelessWidget {
  const FactDecisionTile({
    super.key,
    required this.fact,
    required this.status,
    this.now = const {},
    this.rests = const {},
    this.titleOf,
    this.onOpen,
    required this.onAccept,
    required this.onRetract,
  });

  final AgentFact fact;
  final String status;

  /// What the changed paragraphs say now ([WaitingFact.now]).
  final Map<String, ({String path, String text})?> now;

  /// The paragraphs a new decision rests on ([WaitingFact.rests]).
  final Map<String, ({String path, String text})> rests;

  /// Title of the page at a path.
  final String Function(String path)? titleOf;

  /// Tap on the name of a page opens it.
  final ValueChanged<String>? onOpen;
  final VoidCallback onAccept;
  final VoidCallback onRetract;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final gone = now.values.contains(null);
    final held = now.isNotEmpty;
    final validity = factValidity(fact), about = factAbout(fact);
    final (what, answers) = switch (status) {
      _ when gone => (
        'The text behind this decision is gone',
        'Drop: your AI agents no longer get it.',
      ),
      _ when held => (
        'Does this still hold?',
        'Still holds: your AI agents follow it again. '
            'Drop: they no longer get it.',
      ),
      'edited' => (
        'This decision has other words now. Keep it?',
        'Accept: your AI agents follow the new words. '
            'Reject: they no longer get it.',
      ),
      _ => (
        'Did you decide this?',
        'Accept: your AI agents follow it from now on. '
            'Reject: they never get it.',
      ),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: kSpace16,
        vertical: kSpace8,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: kSpace4,
        children: [
          Text(what, style: text.titleSmall),
          Text(fact.statement, style: text.bodyLarge),
          if (fact.reason case final reason?) Text('Why: $reason'),
          if (!held)
            if (fact.said case final said?)
              _words(context, 'Your words', Text('“$said”')),
          for (final page in held ? now.values.nonNulls : rests.values)
            _words(
              context,
              held
                  ? '${_title(page.path)} says now'
                  : 'Written in ${_title(page.path)}',
              HealLook(page.text),
              path: page.path,
            ),
          Text(
            [factOrigin(fact), ?validity, ?about].join(' '),
            style: text.bodySmall,
          ),
          Text(answers, style: text.bodySmall),
          Wrap(
            alignment: WrapAlignment.end,
            children: [
              if (!gone)
                _answer(
                  held ? 'Still holds' : 'Accept',
                  held ? 'Still holds' : 'Accept decision',
                  onAccept,
                ),
              _answer(
                held ? 'Drop' : 'Reject',
                held ? 'Drop' : 'Reject decision',
                onRetract,
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _title(String path) =>
      titleOf?.call(path) ?? path.split('/').last.replaceFirst('.typ', '');

  Widget _answer(String label, String tip, VoidCallback onPressed) => Tooltip(
    message: tip,
    child: TextButton(
      style: TextButton.styleFrom(
        minimumSize: const Size(kMinTapTarget, kMinTapTarget),
      ),
      onPressed: onPressed,
      child: Text(label),
    ),
  );

  /// Words of the person in a box, as on a repair card; one of a page opens it.
  Widget _words(
    BuildContext context,
    String label,
    Widget words, {
    String? path,
  }) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: kSpace4),
      child: InkWell(
        borderRadius: BorderRadius.circular(kRadiusMedium),
        onTap: path == null || onOpen == null ? null : () => onOpen!(path),
        child: Container(
          padding: const EdgeInsets.all(kSpace8),
          constraints: const BoxConstraints(minHeight: kMinTapTarget),
          decoration: BoxDecoration(
            border: Border.all(color: theme.colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(kRadiusMedium),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: kSpace4,
            children: [
              Text(label, style: theme.textTheme.labelMedium),
              words,
            ],
          ),
        ),
      ),
    );
  }
}
