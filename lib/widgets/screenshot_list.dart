import 'dart:typed_data';

import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';
import 'package:material_ui/material_ui.dart';

import '../controlled_editor.dart' show localTime;
import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/table/content_list.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/date_format.dart';
import 'property_select_chip.dart';
import '../incoming_day.dart';
import 'screenshot_strip.dart';
import 'triage_list.dart';

/// Library > Screenshots.
class ScreenshotList extends StatelessWidget {
  const ScreenshotList({
    super.key,
    required this.notes,
    required this.onReadPath,
    required this.onSetReadStatus,
    required this.onSetRelevance,
    required this.onDelete,
    this.imageResolver,
    this.loading = false,
    this.storage,
    this.prefs = const {},
    this.onPrefsChanged,
    this.searchOpen = false,
    this.searchPaths,
    this.searchReady = true,
    this.searchRevision = 0,
  });

  /// Every note; only the screenshots are listed.
  final List<NoteRef> notes;
  final ValueChanged<String> onReadPath;
  final Future<void> Function(NoteRef note, String status) onSetReadStatus;
  final Future<void> Function(NoteRef note, String relevance) onSetRelevance;
  final Future<void> Function(NoteRef note) onDelete;
  final Future<Uint8List?> Function(String)? imageResolver;
  final bool loading;
  final VaultStorage? storage;
  final Map<String, String> prefs;
  final ValueChanged<Map<String, String>>? onPrefsChanged;
  final bool searchOpen;
  final Future<Set<String>> Function(String query)? searchPaths;
  final bool searchReady;
  final int searchRevision;

  List<ListAction> _actions(NoteRef note) => triageActions(
    note,
    statuses: screenshotStatusOptions,
    statusLabels: screenshotStatusLabels,
    status: screenshotStatusStage(note.properties['status'] as String?),
    onOpen: onReadPath,
    onSetStatus: onSetReadStatus,
    onSetRelevance: onSetRelevance,
    deleteLabel: 'Delete screenshot…',
    onDelete: onDelete,
  );

  List<ContentField<NoteRef>> _fields(List<NoteRef> shots) {
    final months = usedValues(shots.map(_month)).reversed;
    return [
      readField('name', 'Name', _title),
      choiceField(
        'status',
        'Status',
        options: screenshotStatusOptions,
        labels: screenshotStatusLabels,
        value: (note) =>
            screenshotStatusStage(note.properties['status'] as String?),
        write: onSetReadStatus,
      ),
      relevanceField(onSetRelevance),
      readField(
        'category',
        'Category',
        (note) => _category(note) ?? '',
        type: ColumnType.select,
        options: usedValues(shots.map((note) => _category(note) ?? '')),
      ),
      readField(
        'app',
        'App',
        _app,
        type: ColumnType.select,
        options: usedValues(shots.map(_app)),
      ),
      readField('taken', 'Taken', _taken, type: ColumnType.date),
      readField(
        'month',
        'Month',
        (note) => _monthName(_month(note)),
        type: ColumnType.select,
        options: [for (final month in months) _monthName(month)],
        ordered: true,
      ),
      readField(
        'tags',
        'Tags',
        (note) => joinMultiSelect(note.tags),
        type: ColumnType.multiSelect,
        options: usedValues(shots.expand((note) => note.tags)),
      ),
      readField('keywords', 'Keywords', _keywords),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final shots = notesOfKind(notes, 'screenshot');
    return ContentList<NoteRef>(
      name: 'screenshots',
      title: 'Screenshots',
      icon: AppIcons.screenshot,
      items: shots,
      fields: _fields(shots),
      pathOf: (note) => note.path,
      modifiedOf: (note) => note.modifiedMillis,
      onOpen: (note) => onReadPath(note.path),
      chipFields: const ['status', 'category'],
      gallery: true,
      cardOf: (context, note) => _ScreenshotCard(
        note: note,
        imageResolver: imageResolver,
        onOpen: () => onReadPath(note.path),
        actions: () => _actions(note),
      ),
      pictureOf: (note) => ClipRRect(
        borderRadius: BorderRadius.circular(kRadiusSmall),
        child: ScreenshotThumbnail(
          key: ValueKey('screenshot-picture-${note.path}'),
          note: note,
          imageResolver: imageResolver,
          width: kMinTapTarget - kSpace8,
          height: kMinTapTarget - kSpace8,
        ),
      ),
      actionsOf: _actions,
      emptyTitle: 'No screenshots yet',
      emptyHint: 'Pictures you import show here.',
      loading: loading,
      storage: storage,
      prefs: prefs,
      onPrefsChanged: onPrefsChanged,
      searchOpen: searchOpen,
      searchPaths: searchPaths,
      searchReady: searchReady,
      searchRevision: searchRevision,
    );
  }
}

const _categoryIcons = {
  'music-concert': Icons.music_note,
  'event-nightlife': Icons.celebration,
  'food-restaurant': Icons.restaurant,
  'drink-bar': Icons.local_bar,
  'fashion-bags': Icons.shopping_bag,
  'shopping-product': Icons.shopping_cart,
  'travel-place': Icons.flight,
  'art-design': Icons.palette,
  'film-tv': Icons.movie,
  'books': Icons.menu_book,
  'tech-software': Icons.computer,
  'ai-ml': Icons.auto_awesome,
  'job-career': Icons.work,
  'education': Icons.school,
  'sport-fitness': Icons.fitness_center,
  'health': Icons.favorite,
  'home-interior': Icons.home,
  'humor-meme': Icons.sentiment_very_satisfied,
  'chat-message': Icons.chat,
  'map-location': Icons.location_on,
  'other': Icons.category,
};

String? _category(NoteRef note) {
  final property = note.properties['category'];
  if (property is String && property.trim().isNotEmpty) {
    return property.trim().toLowerCase();
  }
  for (final tag in note.tags) {
    final category = tag.trim().toLowerCase();
    if (_categoryIcons.containsKey(category)) return category;
  }
  return null;
}

String _app(NoteRef note) => '${note.properties['source_app'] ?? ''}'.trim();

String _keywords(NoteRef note) => switch (note.properties['keywords']) {
  final List<Object?> words => words.join(', '),
  final words => '${words ?? ''}',
};

String _taken(NoteRef note) {
  final time = screenshotCapturedAt(note);
  if (time == null) return note.date ?? '';
  return time.toIso8601String().substring(0, 10);
}

String _month(NoteRef note) {
  final date = note.date;
  return date != null && date.length >= 7 ? date.substring(0, 7) : '';
}

String _monthName(String month) {
  final day = DateTime.tryParse('$month-01');
  return day == null ? '' : monthYear(day);
}

String _title(NoteRef note) {
  final title = note.title.trim();
  if (title.isNotEmpty &&
      !title.startsWith('Screenshot_') &&
      !RegExp(
        r'\.(png|jpe?g|webp|gif|heic|heif|bmp|tiff?)$',
        caseSensitive: false,
      ).hasMatch(title)) {
    return title;
  }
  final description = note.screenshotDescription.trim();
  if (description.isNotEmpty) {
    final sentence = description
        .replaceAll(RegExp(r'\s+'), ' ')
        .split(RegExp(r'(?<=[.!?。！？])\s+'))
        .first;
    return sentence.characters.length <= 60
        ? sentence
        : '${sentence.characters.take(59)}…';
  }
  return 'Screenshot';
}

class _ScreenshotCard extends StatelessWidget {
  const _ScreenshotCard({
    required this.note,
    required this.imageResolver,
    required this.onOpen,
    required this.actions,
  });

  final NoteRef note;
  final Future<Uint8List?> Function(String)? imageResolver;
  final VoidCallback onOpen;
  final List<ListAction> Function() actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = _title(note);
    final category = _category(note);
    final metadata = [
      if (screenshotCapturedAt(note) case final time?) localTime(time),
      _app(note),
    ].where((part) => part.isNotEmpty).join(' · ');
    final showTitle =
        title.toLowerCase() != 'screenshot' &&
        !RegExp(
          r'^(screenshot|img|dsc|shot)[_-]',
          caseSensitive: false,
        ).hasMatch(title);
    return Card(
      key: ValueKey(note.path),
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusMedium),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        onLongPress: () =>
            showListActions(context, title: title, actions: actions()),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ScreenshotThumbnail(
              note: note,
              imageResolver: imageResolver,
              width: null,
              height: null,
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              // As high as the text, dark from its first line on: a title of
              // two lines stays readable on a white screenshot.
              child: Container(
                padding: const EdgeInsets.fromLTRB(
                  kSpace8,
                  kSpace24,
                  kSpace8,
                  kSpace8,
                ),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, kImageGradientScrim],
                    stops: [0, 0.27],
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (showTitle)
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: kOnImage,
                        ),
                      ),
                    Row(
                      children: [
                        if (category != null) ...[
                          Icon(
                            _categoryIcons[category] ?? Icons.category,
                            size: 14,
                            color: kOnImage,
                            semanticLabel: category,
                          ),
                          const SizedBox(width: kSpace4),
                        ],
                        Expanded(
                          child: Text(
                            metadata,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: kOnImage,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              top: 0,
              right: 0,
              child: ListActionsButton(
                tooltip: 'Screenshot actions',
                style: IconButton.styleFrom(
                  backgroundColor: kImageControlScrim,
                  foregroundColor: kOnImage,
                  minimumSize: const Size(kMinTapTarget, kMinTapTarget),
                  padding: const EdgeInsets.all(kSpace4),
                  shape: const CircleBorder(),
                ),
                icon: const Icon(
                  AppIcons.overflow,
                  size: kIconSmall,
                  color: kOnImage,
                ),
                actions: actions,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
