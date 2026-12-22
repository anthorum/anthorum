import 'dart:async';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart' show notePicture;
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';
import 'package:material_ui/material_ui.dart';

import '../article_jobs.dart';
import '../models.dart';
import '../table/content_list.dart';
import 'app_icons.dart';
import 'constants.dart';
import 'ds/app_tile.dart';
import 'property_select_chip.dart';
import 'task_pictures.dart';
import 'triage_list.dart';

/// Library > Articles.
class ArticleList extends StatelessWidget {
  const ArticleList({
    super.key,
    required this.notes,
    required this.notesByPath,
    required this.progressByPath,
    required this.onReadPath,
    required this.onSetReadStatus,
    required this.onSetRelevance,
    required this.onDelete,
    required this.onImport,
    this.jobs = const [],
    this.noteToCluster = const {},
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

  /// Every note; only the articles are listed.
  final List<NoteRef> notes;
  final Map<String, NoteRef> notesByPath;

  /// How far each article was read, the last opened first.
  final Map<String, double> progressByPath;
  final ValueChanged<String> onReadPath;
  final Future<void> Function(NoteRef note, String status) onSetReadStatus;
  final Future<void> Function(NoteRef note, String relevance) onSetRelevance;
  final Future<void> Function(NoteRef note) onDelete;
  final Future<void> Function() onImport;
  final List<ArticleJob> jobs;
  final Map<String, String> noteToCluster;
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
    statuses: articleStatusOptions,
    statusLabels: articleStatusLabels,
    status: _status(note),
    onOpen: onReadPath,
    onSetStatus: onSetReadStatus,
    onSetRelevance: onSetRelevance,
    deleteLabel: 'Delete article',
    onDelete: onDelete,
  );

  String _progress(NoteRef note) {
    final progress = progressByPath[note.path] ?? 0;
    return progress > 0 ? '${(progress * 100).round()}' : '';
  }

  List<ContentField<NoteRef>> _fields(List<NoteRef> articles) => [
    readField('name', 'Name', (note) => note.title),
    choiceField(
      'status',
      'Status',
      options: articleStatusOptions,
      labels: articleStatusLabels,
      value: _status,
      write: onSetReadStatus,
    ),
    relevanceField(onSetRelevance),
    readField(
      'source',
      'Source',
      (note) => _source(note) ?? '',
      type: ColumnType.select,
      options: usedValues(articles.map((note) => _source(note) ?? '')),
    ),
    readField('progress', 'Progress', _progress, type: ColumnType.number),
    readField(
      'year',
      'Year',
      _year,
      type: ColumnType.select,
      options: usedValues(articles.map(_year)),
    ),
    readField(
      'topic',
      'Topic',
      (note) => noteToCluster[note.path] ?? '',
      type: ColumnType.select,
      options: usedValues(
        articles.map((note) => noteToCluster[note.path] ?? ''),
      ),
    ),
    readField(
      'tags',
      'Tags',
      (note) => joinMultiSelect(note.tags),
      type: ColumnType.multiSelect,
      options: usedValues(articles.expand((note) => note.tags)),
    ),
  ];

  /// The most recently opened unfinished article.
  Widget? _continueReading() {
    for (final MapEntry(key: path, value: progress) in progressByPath.entries) {
      if (progress <= 0 || progress >= 0.98) continue;
      final note = notesByPath[path];
      if (note == null || note.kind != 'article') continue;
      return AppTile(
        key: const Key('articles-continue-reading'),
        flat: true,
        icon: AppIcons.read,
        title: 'Continue reading · ${note.title}',
        meta: LinearProgressIndicator(value: progress),
        trailing: Text('${(progress * 100).round()}%'),
        onTap: () => onReadPath(path),
      );
    }
    return null;
  }

  Widget _picture(NoteRef note) {
    final path = notePicture(note);
    final read = imageResolver;
    return SizedBox.square(
      dimension: kMinTapTarget - kSpace8,
      child: path == null || read == null
          ? const Icon(Icons.article_outlined)
          : TaskPictureThumb(path: path, read: read),
    );
  }

  Widget _card(BuildContext context, NoteRef note) {
    final subtitle = [
      ?_source(note),
      if (note.tags.isNotEmpty) note.tags.map((tag) => '#$tag').join(' '),
    ].join(' · ');
    return ContentCard(
      key: ValueKey(note.path),
      leading: const Icon(Icons.article_outlined),
      title: note.title,
      subtitle: subtitle,
      details: _details(context, note),
      actions: () => _actions(note),
      onOpen: () => onReadPath(note.path),
    );
  }

  Widget _details(BuildContext context, NoteRef note) {
    final status = _status(note);
    final progress = progressByPath[note.path] ?? 0;
    final scheme = Theme.of(context).colorScheme;
    final (background, foreground) = switch (status) {
      'reading' => (scheme.tertiaryContainer, scheme.onTertiaryContainer),
      'read' => (scheme.secondaryContainer, scheme.onSecondaryContainer),
      _ => (scheme.surfaceContainerHighest, scheme.onSurfaceVariant),
    };
    return Wrap(
      spacing: kSpace8,
      runSpacing: kSpace4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (progress > 0 && progress < 1)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${(progress * 100).round()}%',
                style: Theme.of(context).textTheme.labelSmall,
              ),
              const SizedBox(width: kSpace4),
              SizedBox(
                width: 40,
                child: LinearProgressIndicator(value: progress),
              ),
            ],
          ),
        PropertySelectChip(
          value: status,
          options: articleStatusOptions,
          labels: articleStatusLabels,
          tooltip: 'Change status',
          backgroundColor: background,
          foregroundColor: foreground,
          onChanged: (next) => unawaited(onSetReadStatus(note, next)),
        ),
        PropertySelectChip(
          value: note.properties['relevance'] as String?,
          options: relevanceOptions,
          labels: relevanceLabels,
          tooltip: 'Set relevance',
          placeholder: '★',
          onChanged: (next) => unawaited(onSetRelevance(note, next)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final articles = notesOfKind(notes, 'article');
    final resume = _continueReading();
    return ContentList<NoteRef>(
      name: 'articles',
      title: 'Articles',
      icon: Icons.article_outlined,
      items: articles,
      // Progress and topics change without the notes changing.
      revision: Object.hashAll([
        for (final note in articles) ...[
          progressByPath[note.path],
          noteToCluster[note.path],
        ],
      ]),
      fields: _fields(articles),
      pathOf: (note) => note.path,
      modifiedOf: (note) => note.modifiedMillis,
      onOpen: (note) => onReadPath(note.path),
      chipFields: const ['status'],
      cardOf: _card,
      pictureOf: _picture,
      actionsOf: _actions,
      addActions: [
        ListAction(
          'Import Markdown articles',
          Icons.file_upload_outlined,
          () => unawaited(onImport()),
        ),
      ],
      top: [
        for (final job in jobs)
          ListTile(
            key: ValueKey(job.path),
            leading: Icon(
              job.status == 'processing'
                  ? Icons.hourglass_top
                  : AppIcons.queued,
            ),
            title: Text(job.title ?? job.url),
            subtitle: Text(
              '${job.status == 'processing' ? 'Processing' : 'Queued'} · ${job.url}',
            ),
          ),
        ?resume,
      ],
      emptyTitle: 'No articles yet',
      emptyHint: 'Import an article to get started.',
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

String _status(NoteRef note) =>
    articleStatusStage(note.properties['status'] as String?);

String? _source(NoteRef note) {
  final url = note.properties['url'] as String?;
  final host = url == null ? null : Uri.tryParse(url)?.host;
  if (host != null && host.isNotEmpty) return host;
  final name = note.properties['import_source_name'] as String?;
  return name == null || name.isEmpty ? null : name;
}

String _year(NoteRef note) {
  final fromDate = note.date?.split('-').first;
  if (fromDate != null && fromDate.length == 4) return fromDate;
  final millis = note.modifiedMillis;
  return millis == null
      ? ''
      : '${DateTime.fromMillisecondsSinceEpoch(millis).year}';
}
