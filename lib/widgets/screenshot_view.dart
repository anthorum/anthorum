// Surface: libraryScreenshots
import 'dart:async';
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';
import '../audio/audio_note_doc.dart';
import 'text_note_widgets.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_core/models.dart';
import '../audio/processing_policy.dart' show kTranslatedLanguages;
import '../incoming_day.dart';
import 'package:anthorum_ui/ds/kept_picture.dart';
import '../controlled_editor.dart' show localTime;
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/widgets/picture_split.dart';

/// Section bodies of a screenshot note source: '== Description' and '== Text'
/// headings; Typst backslash escapes (\- \# \_ \* \\ etc.) are undone.
Map<String, String> screenshotSections(String source) {
  final lines = source.split('\n');
  final raw = <String, String>{};
  String? current;
  final buffer = <String>[];
  for (final line in lines) {
    if (line.startsWith('== ')) {
      if (current != null) {
        raw[current] = buffer.join('\n');
      }
      current = line.substring(3).trim();
      buffer.clear();
    } else if (current != null) {
      buffer.add(line);
    }
  }
  if (current != null) {
    raw[current] = buffer.join('\n');
  }
  final sections = <String, String>{};
  for (final entry in raw.entries) {
    final body = entry.value.trim();
    final unescaped = body.replaceAllMapped(
      RegExp(r'\\(.)'),
      (m) => m.group(1)!,
    );
    sections[entry.key] = unescaped;
  }
  return sections;
}

class ScreenshotView extends StatelessWidget {
  const ScreenshotView({
    super.key,
    required this.note,
    required this.source,
    required this.imageResolver,
    this.onEdit,
    this.onBack,
    this.readSource,
    this.translationJob,
    this.requestTranslation,
    this.onOpenAsPage,
  });
  final NoteRef note;
  final String source;
  final Future<Uint8List?> Function(String path) imageResolver;
  final VoidCallback? onEdit;
  final Future<String> Function()? readSource;
  final Future<Map<String, Object?>?> Function(String target)? translationJob;
  final Future<void> Function(String target, String sourceLanguage)?
  requestTranslation;
  final Future<void> Function(String language, List<String> lines)?
  onOpenAsPage;

  /// Shown as an arrow over the picture when this view fills the screen
  /// (read mode has no app bar of its own).
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final details = _detailsChildren(context);
    final body = LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= kPictureSplitWidth) {
          return PictureSplit(
            picture: _ScreenshotPicture(
              key: const ValueKey('screenshot-picture'),
              note: note,
              imageResolver: imageResolver,
            ),
            details: details,
          );
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            _ScreenshotPicture(
              key: const ValueKey('screenshot-picture'),
              note: note,
              imageResolver: imageResolver,
            ),
            DraggableScrollableSheet(
              key: const ValueKey('screenshot-details-sheet'),
              initialChildSize: 0.2,
              minChildSize: 0.12,
              maxChildSize: 0.9,
              snap: true,
              builder: (context, controller) {
                return Material(
                  color: scheme.surface,
                  elevation: kElevation3,
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(kRadiusExtraLarge),
                  ),
                  child: ListView(
                    controller: controller,
                    padding: EdgeInsets.all(kSpace16),
                    children: [
                      Center(
                        child: Container(
                          width: 32,
                          height: 4,
                          decoration: BoxDecoration(
                            color: scheme.outlineVariant,
                            borderRadius: BorderRadius.all(
                              Radius.circular(kRadiusSmall),
                            ),
                          ),
                        ),
                      ),
                      ...details,
                    ],
                  ),
                );
              },
            ),
          ],
        );
      },
    );
    if (onBack == null) return body;
    return Stack(
      fit: StackFit.expand,
      children: [
        body,
        SafeArea(
          child: Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: EdgeInsets.all(kSpace8),
              child: IconButton.filledTonal(
                key: const ValueKey('screenshot-back'),
                tooltip: 'Back',
                icon: const Icon(Icons.arrow_back),
                onPressed: onBack,
              ),
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _detailsChildren(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final children = <Widget>[];

    final titleRow = Row(
      children: [
        Expanded(child: Text(note.title, style: textTheme.titleLarge)),
        if (onEdit != null)
          IconButton(
            tooltip: 'Edit',
            icon: const Icon(AppIcons.edit),
            onPressed: onEdit,
          ),
      ],
    );
    children.add(titleRow);

    final captured = screenshotCapturedAt(note);
    final sourceApp = note.properties['source_app'];
    final metaParts = <String>[];
    if (captured != null) {
      metaParts.add(localTime(captured));
    }
    if (sourceApp != null) {
      metaParts.add(sourceApp.toString());
    }
    if (metaParts.isNotEmpty) {
      children.add(
        Padding(
          padding: EdgeInsets.only(top: kSpace4),
          child: Text(
            metaParts.join(' · '),
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    final keywords = note.properties['keywords'];
    final chips = keywords is List
        ? keywords.whereType<String>().toList()
        : const <String>[];
    if (chips.isNotEmpty) {
      children.add(
        Wrap(
          spacing: kSpace4,
          runSpacing: kSpace4,
          children: [for (final k in chips) Chip(label: Text(k))],
        ),
      );
    }

    final sections = screenshotSections(source);
    for (final name in ['Description']) {
      final body = sections[name];
      if (body == null || body.isEmpty) continue;
      children.add(
        Padding(
          padding: EdgeInsets.only(top: kSpace16),
          child: Text(name, style: textTheme.titleMedium),
        ),
      );
      children.add(SizedBox(height: kSpace8));
      children.add(SelectableText(body));
    }

    if (sections['Text']?.isNotEmpty ?? false) {
      children.add(
        ScreenshotTextView(
          key: ValueKey(note.path),
          source: source,
          readSource: readSource,
          translationJob: translationJob,
          requestTranslation: requestTranslation,
          onOpenAsPage: onOpenAsPage,
        ),
      );
    }
    return children;
  }
}

/// OCR and translations share the audio text controls, with line-order alignment.
class ScreenshotTextView extends StatefulWidget {
  const ScreenshotTextView({
    super.key,
    required this.source,
    this.readSource,
    this.translationJob,
    this.requestTranslation,
    this.onOpenAsPage,
  });

  final String source;
  final Future<String> Function()? readSource;
  final Future<Map<String, Object?>?> Function(String target)? translationJob;
  final Future<void> Function(String target, String sourceLanguage)?
  requestTranslation;
  final Future<void> Function(String language, List<String> lines)?
  onOpenAsPage;

  @override
  State<ScreenshotTextView> createState() => _ScreenshotTextViewState();
}

/// Cheap OCR-text guess: 'ru', 'pt' or 'en'; null when too little text.
/// shortcut: three languages only, upgrade when the bar offers more.
String? guessTextLanguage(String text) {
  final letters = RegExp(r'\p{L}', unicode: true).allMatches(text).length;
  if (letters < 40) return null;
  final cyrillic = RegExp(r'[а-яёА-ЯЁ]').allMatches(text).length;
  if (cyrillic * 2 > letters) return 'ru';
  final pt = RegExp(
    r'[ãõç]|ção| de | que | não | para | com ',
    caseSensitive: false,
  ).allMatches(text).length;
  return pt >= 2 ? 'pt' : 'en';
}

class _ScreenshotTextViewState extends State<ScreenshotTextView> {
  late String _source = widget.source;
  String? _language;
  String? _view;
  bool _parallel = true;
  bool _opening = false;
  bool _refreshing = false;
  int _generation = 0;
  final _statuses = <String, String>{};
  Timer? _poll;

  Map<String, List<AudioComment>> get _translations => {
    for (final lang in translationLangs(_source))
      lang: parseTranslation(_source, lang),
  };

  List<String> get _original => [
    for (final line in (screenshotSections(_source)['Text'] ?? '').split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  ];

  String? get _guessed => guessTextLanguage(_original.join(' '));

  String get _sourceLanguage => _language ?? _guessed ?? 'source';

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    _poll = Timer.periodic(const Duration(seconds: 8), (_) => _tick());
  }

  @override
  void didUpdateWidget(ScreenshotTextView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.source != oldWidget.source) {
      _generation++;
      _source = widget.source;
    }
  }

  /// Looks since the last change without a running job.
  int _idleTicks = 0;

  void _tick() {
    if (_statuses.values.any((s) => s == 'queued' || s == 'processing')) {
      _idleTicks = 0;
      unawaited(_refresh());
      return;
    }
    if (kTranslatedLanguages.every(
      (l) => l == _sourceLanguage || _translations.containsKey(l),
    )) {
      return;
    }
    // A computer may queue the rest at any time or never: only the job files
    // are read, after 8, 16 and 32 seconds and then every 64.
    _idleTicks++;
    if (_idleTicks % 8 == 0 || const {1, 2, 4}.contains(_idleTicks)) {
      unawaited(_refresh(note: false));
    }
  }

  /// Reads the job files, and the page with them ([note]) or when a job says
  /// that its text is written.
  Future<void> _refresh({bool note = true}) async {
    if (_refreshing) return;
    _refreshing = true;
    final generation = _generation;
    try {
      final jobs = <String, String>{};
      String? language;
      final have = _translations.keys.toSet();
      for (final target in {...kTranslatedLanguages, ...have}) {
        final job = await widget.translationJob?.call(target);
        if (!mounted || generation != _generation) return;
        if (job?['status'] case final String status) jobs[target] = status;
        if (job?['lang'] case final String lang when lang != 'auto') {
          language = lang;
        }
      }
      note |= jobs.entries.any(
        (e) => e.value == 'done' && !have.contains(e.key),
      );
      final source = note ? await widget.readSource?.call() : null;
      if (!mounted || generation != _generation) return;
      if ((source == null || source == _source) &&
          (language == null || language == _language) &&
          jobs.entries.every((e) => _statuses[e.key] == e.value)) {
        return;
      }
      _idleTicks = 0;
      setState(() {
        if (source != null) _source = source;
        final viewingSource = _view == _sourceLanguage;
        _language = language ?? _language;
        if (viewingSource) _view = _sourceLanguage;
        _statuses.addAll(jobs);
      });
    } on Exception catch (_) {
      // A sync replacement can be incomplete; keep the last visible snapshot.
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _request(String target) async {
    _generation++;
    setState(() => _statuses[target] = 'queued');
    try {
      await widget.requestTranslation?.call(
        target,
        _language ?? _guessed ?? 'auto',
      );
      if (mounted) unawaited(_refresh());
    } catch (error, stack) {
      if (!mounted) return;
      setState(() => _statuses[target] = 'failed');
      showError(
        ScaffoldMessenger.of(context),
        'request the translation',
        error,
        stack: stack,
      );
    }
  }

  Future<void> _textAction(bool openPage) async {
    final translations = _translations;
    final original = _original;
    final target = translations.containsKey(_view)
        ? _view
        : translations.keys.firstOrNull;
    final choice = await chooseNoteText(
      context,
      originalAvailable: original.isNotEmpty,
      languages: translations.keys,
      target: target,
      current: translations.containsKey(_view) ? _view : 'original',
    );
    if (choice == null || !mounted) return;
    final language = choice == 'parallel' ? target! : choice;
    final translated = translations[language] ?? const <AudioComment>[];
    final lines = choice == 'original'
        ? original
        : choice == 'parallel'
        ? [
            for (
              var i = 0;
              i < original.length || i < translated.length;
              i++
            ) ...[
              if (i < original.length) original[i],
              if (i < translated.length)
                parseTranscriptText(translated[i].text).text,
            ],
          ]
        : translated
              .map((line) => parseTranscriptText(line.text).text)
              .toList();
    if (!openPage) {
      await copyNoteText(context, lines.join('\n'));
      return;
    }
    setState(() => _opening = true);
    try {
      await widget.onOpenAsPage?.call(
        choice == 'original' ? _sourceLanguage : language,
        lines,
      );
    } catch (error, stack) {
      if (mounted) {
        showError(
          ScaffoldMessenger.of(context),
          'open the text page',
          error,
          stack: stack,
        );
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final translations = _translations;
    final view = _view ?? translations.keys.firstOrNull ?? _sourceLanguage;
    final translation = view == _sourceLanguage ? null : translations[view];
    final original = _original;
    final shown = _parallel || translation == null
        ? original
        : translation.map((line) => line.text).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Text',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'Text menu',
              onSelected: (action) => unawaited(_textAction(action == 'page')),
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'copy', child: Text('Copy all')),
                PopupMenuItem(
                  value: 'page',
                  enabled: !_opening && widget.onOpenAsPage != null,
                  child: const Text('Open as page'),
                ),
              ],
            ),
          ],
        ),
        AudioLanguageBar(
          selected: const [],
          original: null,
          sourceLanguage: _sourceLanguage,
          translated: translations.keys.toSet(),
          translating: _statuses,
          view: view,
          onView: (lang) => setState(() => _view = lang),
          onRequest: (lang) => unawaited(_request(lang)),
          canRequest: widget.requestTranslation != null,
          requestMissing: true,
          parallel: _parallel,
          onParallelChanged: (value) => setState(() => _parallel = value),
        ),
        for (var i = 0; i < shown.length; i++)
          AudioTranscriptRow(
            segment: (ms: 0, text: shown[i]),
            translation:
                _parallel && translation != null && i < translation.length
                ? translation[i].text
                : null,
            showTimestamp: false,
            onTap: null,
          ),
      ],
    );
  }
}

/// Owns the image future so it is created exactly once and survives the many
/// page rebuilds that sync/index updates trigger.
class _ScreenshotPicture extends StatefulWidget {
  const _ScreenshotPicture({
    super.key,
    required this.note,
    required this.imageResolver,
  });
  final NoteRef note;
  final Future<Uint8List?> Function(String path) imageResolver;

  @override
  State<_ScreenshotPicture> createState() => _ScreenshotPictureState();
}

class _ScreenshotPictureState extends State<_ScreenshotPicture> {
  final _picture = KeptPicture();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      color: scheme.surfaceContainerHighest,
      child: InteractiveViewer(
        maxScale: 5,
        child: FutureBuilder<Uint8List?>(
          future: _picture.of(
            screenshotAssetPath(widget.note),
            widget.imageResolver,
          ),
          builder: (context, snapshot) {
            final bytes = snapshot.data;
            if (bytes == null) {
              return const Center(
                child: Icon(Icons.image_not_supported_outlined),
              );
            }
            return Image.memory(
              bytes,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) =>
                  const Center(child: Icon(Icons.broken_image_outlined)),
            );
          },
        ),
      ),
    );
  }
}
