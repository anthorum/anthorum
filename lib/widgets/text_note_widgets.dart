import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:anthorum_audio/anthorum_audio.dart' show formatTimestamp;

import '../audio/audio_note_doc.dart';
import '../audio/processing_policy.dart'
    show kLanguageNames, kTranslatedLanguages;
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/loading.dart';

Future<void> copyNoteText(BuildContext context, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) showSnack(context, 'Copied');
}

/// Language choices and translation retries for an audio transcript.
class AudioLanguageBar extends StatelessWidget {
  const AudioLanguageBar({
    super.key,
    required this.selected,
    required this.original,
    required this.translated,
    required this.translating,
    required this.view,
    required this.onView,
    required this.onRequest,
    required this.canRequest,
    this.requestMissing = false,
    this.sourceLanguage,
    this.parallel,
    this.onParallelChanged,
  });

  final List<String> selected;
  final String? original;
  final String? sourceLanguage;
  final Set<String> translated;
  final Map<String, String> translating;
  final String? view;
  final ValueChanged<String> onView;
  final ValueChanged<String> onRequest;
  final bool canRequest;
  final bool requestMissing;
  final bool? parallel;
  final ValueChanged<bool>? onParallelChanged;

  @override
  Widget build(BuildContext context) {
    final shown = {
      // The chosen languages; a view without a choice offers all of them.
      if (selected.isEmpty) ...kTranslatedLanguages,
      ...selected,
      ...translated,
      ...translating.keys,
    };
    final requestable = {
      for (final language in shown)
        if (canRequest &&
            (translating[language] == 'failed' ||
                (requestMissing &&
                    translating[language] != 'queued' &&
                    translating[language] != 'processing')))
          language,
    };
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(
        horizontal: kSpace12,
        vertical: kSpace4,
      ),
      child: Row(
        spacing: kSpace8,
        children: [
          if (parallel != null) ...[
            FilterChip(
              tooltip: 'Side by side',
              selected: parallel!,
              label: Icon(
                parallel! ? Icons.view_column : Icons.view_column_outlined,
                size: kIconSmall,
              ),
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onSelected: onParallelChanged,
            ),
            if (sourceLanguage != null)
              Tooltip(
                message: 'Original',
                child: ChoiceChip(
                  label: Text(
                    sourceLanguage == 'source'
                        ? 'Original'
                        : sourceLanguage!.toUpperCase(),
                  ),
                  selected: view == sourceLanguage,
                  onSelected: (_) => onView(sourceLanguage!),
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
          ],
          for (final l in shown.where(
            (l) => parallel == null || l != sourceLanguage,
          ))
            if ((original == l) || translated.contains(l))
              ChoiceChip(
                label: Text(l.toUpperCase()),
                selected: view == l,
                onSelected: (_) => onView(l),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                showCheckmark: false,
              )
            else if (requestable.contains(l) && l != sourceLanguage)
              ActionChip(
                tooltip: translating[l] == 'failed'
                    ? 'Retry ${l.toUpperCase()}'
                    : 'Translate to ${l.toUpperCase()}',
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: kSpace4,
                  children: [
                    Text(l.toUpperCase()),
                    Icon(
                      requestMissing && translating[l] != 'failed'
                          ? Icons.translate
                          : Icons.refresh,
                      size: kIconSmall,
                    ),
                  ],
                ),
                onPressed: () => onRequest(l),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              )
            else if (l != sourceLanguage)
              Chip(
                avatar:
                    translating[l] == 'queued' || translating[l] == 'processing'
                    ? const SizedBox(
                        width: kIconSmall,
                        height: kIconSmall,
                        child: LoadingIndicator(strokeWidth: 2),
                      )
                    : null,
                label: Text(l.toUpperCase()),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
        ],
      ),
    );
  }
}

/// One seek target shared by the original line and its optional translation.
class AudioTranscriptRow extends StatelessWidget {
  const AudioTranscriptRow({
    super.key,
    required this.segment,
    required this.onTap,
    this.translation,
    this.active = false,
    this.showTimestamp = true,
  });

  final AudioComment segment;
  final String? translation;
  final bool active;
  final bool showTimestamp;
  final VoidCallback? onTap;

  Widget _text(BuildContext context, String source, {bool muted = false}) {
    final parsed = parseTranscriptText(source);
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    final style = theme.textTheme.bodyMedium?.copyWith(
      color: muted || parsed.doubtful || parsed.nonSpeech || parsed.untranslated
          ? color
          : null,
      fontStyle: parsed.untranslated ? FontStyle.italic : null,
      decoration: parsed.doubtful ? TextDecoration.underline : null,
    );
    if (parsed.nonSpeech) {
      return Text(parsed.text, style: style);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (parsed.doubtful) ...[
          Tooltip(
            message: 'Doubtful text',
            child: Badge(
              backgroundColor: theme.colorScheme.surfaceContainerHighest,
              textColor: color,
              label: const Text('?'),
            ),
          ),
          const SizedBox(width: kSpace8),
        ],
        Expanded(child: Text(parsed.text, style: style)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final gap = parseTranscriptText(segment.text).nonSpeech;
    return ListTile(
      dense: true,
      selected: active,
      leading: !showTimestamp
          ? null
          : Text(
              formatTimestamp(segment.ms),
              style: gap
                  ? TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    )
                  : null,
            ),
      title: _text(context, segment.text),
      subtitle: translation == null || gap
          ? null
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              // Its own action would split the row and leave it without a
              // name; Copy all has the translation too.
              excludeFromSemantics: true,
              onLongPress: () => unawaited(
                copyNoteText(context, parseTranscriptText(translation!).text),
              ),
              child: _text(context, translation!, muted: true),
            ),
      onTap: onTap,
      onLongPress: () => unawaited(
        copyNoteText(context, parseTranscriptText(segment.text).text),
      ),
    );
  }
}

/// Copy/page actions share the same original, translated and parallel choices.
/// [current] is the text on screen now ('original' or a language code); its
/// row is marked.
Future<String?> chooseNoteText(
  BuildContext context, {
  required bool originalAvailable,
  required Iterable<String> languages,
  required String? target,
  String? current,
  bool allowParallel = true,
}) async {
  Widget? mark(String value) =>
      value == current ? const Icon(Icons.check) : null;
  return showAppSheet<String>(
    context,
    builder: (context) => AppSheet(
      title: 'Which text?',
      children: [
        ListTile(
          title: const Text('Original'),
          enabled: originalAvailable,
          selected: current == 'original',
          trailing: mark('original'),
          onTap: () => Navigator.pop(context, 'original'),
        ),
        for (final lang in languages)
          ListTile(
            title: Text(kLanguageNames[lang] ?? lang.toUpperCase()),
            selected: current == lang,
            trailing: mark(lang),
            onTap: () => Navigator.pop(context, lang),
          ),
        if (allowParallel)
          ListTile(
            title: const Text('Side by side'),
            subtitle: target == null
                ? null
                : Text(kLanguageNames[target] ?? target.toUpperCase()),
            enabled: target != null && originalAvailable,
            onTap: () => Navigator.pop(context, 'parallel'),
          ),
      ],
    ),
  );
}
