import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/values.dart';

import 'package:anthorum_ui/diagnostics/app_log.dart';

import 'index_views.dart';
import 'vault.dart' show pageStem;

enum ReviewQueueType {
  mentions('Enrich mentions'),
  audio('Tasks and dates'),
  fill('Fill info'),
  ocr('OCR rows'),
  bookings('OpenLabTwin bookings'),
  heal('Repairs'),
  slm('Small models');

  const ReviewQueueType(this.label);
  final String label;
}

const reviewQueueTypes = ReviewQueueType.values;

/// Ready classes the user has not answered: classReadiness over the index and the enrich ledger, then slmSuggestions over the decision rows.
Future<List<ClassReadiness>> loadSlmCards(
  VaultStorage storage,
  VaultIndex index,
) async {
  final rows = classReadiness(
    index,
    await loadEnrichFeedback(storage),
    (await loadOntology(storage)).ontology,
  );
  return slmSuggestions(
    rows,
    await loadDecisions(storage, includeEnrichment: false),
  );
}

/// Appends one Decision row (source `slm`, item `slm:<kind>`, action accepted, rejected or seen) to `_system/decisions/<device>.jsonl`.
Future<void> answerSlmCard(
  VaultStorage storage,
  String device,
  String kind,
  String action,
) => appendDecisions(storage, device, [
  Decision(
    at: DateTime.now().toUtc().toIso8601String(),
    device: device,
    item: slmDecisionItem(kind),
    source: slmDecisionSource,
    action: action,
  ),
]);

class OcrReviewRow {
  const OcrReviewRow(this.id, this.dataset, this.date, this.fields);
  final String id, dataset, date, fields;
}

Future<List<OcrReviewRow>> loadOcrReviewRows(
  VaultStorage storage,
  Iterable<String> mounts,
  Iterable<Decision> decisions, {
  int offset = 0,
  int limit = 20,
  ActionableSidecarSummary? summary,
}) async {
  return (summary ?? ActionableSidecarSummary()).ocr(
    storage,
    mounts,
    decisions,
    offset: offset,
    limit: limit,
  );
}

/// An Incoming "Add task" / "Add to agenda" item from an audio or screenshot
/// sidecar; [source] is the Decision source it is recorded under.
class AudioProposal {
  const AudioProposal(
    this.id,
    this.note,
    this.text,
    this.kind,
    this.date, {
    this.source = 'audio',
    this.time,
    this.place,
    String? title,
  }) : title = title ?? text;
  final String id, note, text, kind, source;
  final String? date, time, place;

  /// Event title without the time/place suffix in [text].
  final String title;

  AudioProposal at(String note) => note == this.note
      ? this
      : AudioProposal(
          id,
          note,
          text,
          kind,
          date,
          source: source,
          time: time,
          place: place,
          title: title,
        );
}

/// Where the page is now that a worker knew as [path]: a rename leaves the
/// worker's file as it is, and the ledger knows which page had the old name.
String _pageNow(String path, VaultIndex? index, Map<String, String> redirects) {
  if (index == null || index.notesByPath.containsKey(path)) return path;
  final id = redirects[pageStem(path)] ?? '';
  if (id.isEmpty) return path;
  return index.notesView.where((note) => note.id == id).firstOrNull?.path ??
      path;
}

/// Caches parsed actionable sidecars by provider identity and file metadata.
/// Each changed input is read through a bounded stream to keep a corrupt or
/// unexpectedly large sidecar from monopolizing the Incoming refresh.
class ActionableSidecarSummary {
  static const _maxSidecarBytes = 1024 * 1024;
  final _files = <(Object, String), _CachedSidecar>{};

  Future<List<AudioProposal>> audio(
    VaultStorage storage,
    Iterable<Decision> decisions, {
    VaultIndex? index,
    int offset = 0,
    int limit = 20,
  }) async =>
      _page(await undecided(storage, decisions, index: index), offset, limit);

  /// Every action item nobody has decided on, or only those of [only]. With
  /// [index] each names its page as it is called now.
  Future<List<AudioProposal>> undecided(
    VaultStorage storage,
    Iterable<Decision> decisions, {
    VaultIndex? index,
    String? only,
  }) async {
    final rows = <AudioProposal>[];
    for (final (folder, source, prefix) in _actionSources) {
      if (only != null && only != source) continue;
      try {
        for (final file in await storage.list(path: folder)) {
          if (file.isDirectory || !file.path.endsWith('.json')) continue;
          try {
            final cached = await _read(
              storage,
              file,
              parse: (text) =>
                  _parseAudio(text, source: source, notePrefix: prefix),
            );
            rows.addAll(cached.audio);
          } catch (error, stack) {
            // The other recordings still show.
            AppLog.instance?.record('read ${file.path}', error, stack);
          }
        }
      } catch (error, stack) {
        AppLog.instance?.record('list $folder', error, stack);
      }
    }
    final decided = {
      for (final (_, source, _) in _actionSources)
        ..._decided(decisions, source).map((id) => (source, id)),
    };
    final redirects = redirectMap([...decisions]);
    return [
      for (final row in rows)
        if (!decided.contains((row.source, row.id)))
          row.at(_pageNow(row.note, index, redirects)),
    ];
  }

  Future<List<OcrReviewRow>> ocr(
    VaultStorage storage,
    Iterable<String> mounts,
    Iterable<Decision> decisions, {
    int offset = 0,
    int limit = 20,
  }) async {
    final rows = <OcrReviewRow>[];
    for (final mount in mounts) {
      try {
        final root = 'ext/$mount';
        final manifest = await storage.stat('$root/manifest.json');
        final manifestText = manifest == null
            ? ''
            : await _readTextBounded(storage, manifest.path);
        var template = mount;
        var created = '';
        try {
          final data = jsonDecode(manifestText) as Map;
          if (data['template_id'] is String) {
            template = data['template_id'] as String;
          }
          if (data['created'] is String) created = data['created'] as String;
        } catch (_) {}
        final file = await storage.stat('$root/rows.jsonl');
        if (file == null || file.isDirectory) continue;
        final cached = await _read(
          storage,
          file,
          parse: (text) => _parseOcr(text, mount, template, created),
        );
        rows.addAll(cached.ocr);
      } catch (error, stack) {
        AppLog.instance?.record('read the scans of $mount', error, stack);
      }
    }
    final decided = _decided(decisions, 'ocr');
    return _page(
      rows.where((row) => !decided.contains(row.id)).toList(),
      offset,
      limit,
    );
  }

  Set<String> _decided(Iterable<Decision> decisions, String source) => decisions
      .where(
        (d) =>
            d.source == source &&
            (d.action == 'accepted' || d.action == 'rejected'),
      )
      .map((d) => d.item)
      .toSet();

  Future<_CachedSidecar> _read<T>(
    VaultStorage storage,
    VaultStorageEntry file, {
    required List<T> Function(String text) parse,
  }) async {
    final key = (storage.syncIdentity, file.path);
    final old = _files[key];
    final cacheable = file.size != null && file.modified != null;
    if (cacheable &&
        old != null &&
        old.size == file.size &&
        old.modified == file.modified) {
      return old;
    }
    final text = await _readTextBounded(storage, file.path);
    final Object parsed = parse(text);
    final value = _CachedSidecar(
      file.size,
      file.modified,
      audio: parsed is List<AudioProposal> ? parsed : const [],
      ocr: parsed is List<OcrReviewRow> ? parsed : const [],
    );
    if (cacheable) {
      _files[key] = value;
    } else {
      _files.remove(key);
    }
    return value;
  }
}

class _CachedSidecar {
  const _CachedSidecar(
    this.size,
    this.modified, {
    this.audio = const [],
    this.ocr = const [],
  });
  final int? size;
  final DateTime? modified;
  final List<AudioProposal> audio;
  final List<OcrReviewRow> ocr;
}

Future<String> _readTextBounded(VaultStorage storage, String path) async {
  final stream = storage.openRead(
    path,
    0,
    ActionableSidecarSummary._maxSidecarBytes,
  );
  if (stream == null) {
    if ((await storage.stat(path))?.size case final size?
        when size > ActionableSidecarSummary._maxSidecarBytes) {
      return '';
    }
    final bytes = await storage.readBytes(path);
    return utf8.decode(
      bytes.take(ActionableSidecarSummary._maxSidecarBytes).toList(),
      allowMalformed: true,
    );
  }
  final bytes = <int>[];
  await for (final chunk in stream) {
    final remaining = ActionableSidecarSummary._maxSidecarBytes - bytes.length;
    if (remaining <= 0) break;
    bytes.addAll(chunk.take(remaining));
    if (chunk.length > remaining) break;
  }
  return utf8.decode(bytes, allowMalformed: true);
}

/// Sidecar folders with Incoming "Add task" / "Add to agenda" items, the
/// Decision source for each, and the folder their notes must live in.
const _actionSources = [
  ('_system/enrich/audio', 'audio', 'notes/'),
  ('_system/enrich/actions', 'screenshot', 'screenshots/'),
];

List<AudioProposal> _parseAudio(
  String text, {
  String source = 'audio',
  String notePrefix = 'notes/',
}) {
  final date = RegExp(r'^\d{4}-\d{2}-\d{2}$');
  final time = RegExp(r'^\d{2}:\d{2}$');
  try {
    final data = jsonDecode(text) as Map;
    final note = data['note'];
    if (note is! String ||
        !note.startsWith(notePrefix) ||
        !note.endsWith('.typ')) {
      return [];
    }
    return [
      for (final item in data['items'] as List)
        if (item is Map &&
            item['id'] is String &&
            item['text'] is String &&
            // Found tags are no question.
            item['kind'] != 'tags' &&
            (item['text'] as String).trim().isNotEmpty)
          AudioProposal(
            item['id'] as String,
            note,
            item['text'] as String,
            item['kind'] == 'alias'
                ? 'alias'
                : item['kind'] == 'agenda' && item['date'] is String
                ? 'agenda'
                : 'task',
            item['date'] is String && date.hasMatch(item['date'] as String)
                ? item['date'] as String
                : null,
            source: source,
            title:
                item['title'] is String &&
                    (item['title'] as String).trim().isNotEmpty
                ? (item['title'] as String).trim()
                : null,
            time:
                item['time'] is String && time.hasMatch(item['time'] as String)
                ? item['time'] as String
                : null,
            place:
                item['place'] is String &&
                    (item['place'] as String).trim().isNotEmpty
                ? (item['place'] as String).trim()
                : null,
          ),
    ];
  } catch (_) {
    return [];
  }
}

List<OcrReviewRow> _parseOcr(
  String text,
  String mount,
  String template,
  String created,
) {
  final rows = <OcrReviewRow>[];
  for (final line in const LineSplitter().convert(text)) {
    try {
      final row = jsonDecode(line) as Map;
      final hash = row['source_photo_hash'];
      final fields = row['fields'];
      if (row['review'] != true ||
          hash is! String ||
          hash.isEmpty ||
          fields is! Map) {
        continue;
      }
      rows.add(
        OcrReviewRow(
          'ocr:$mount:$hash',
          template,
          created,
          fields.entries
              .map(
                (e) =>
                    '${e.key}: ${e.value is Map ? e.value['value'] : e.value}',
              )
              .join('\n'),
        ),
      );
    } catch (_) {}
  }
  return rows;
}

Future<List<AudioProposal>> loadAudioProposals(
  VaultStorage storage,
  Iterable<Decision> decisions, {
  VaultIndex? index,
  int offset = 0,
  int limit = 20,
  ActionableSidecarSummary? summary,
}) async {
  return (summary ?? ActionableSidecarSummary()).audio(
    storage,
    decisions,
    index: index,
    offset: offset,
    limit: limit,
  );
}

List<T> _page<T>(List<T> rows, int offset, int limit) {
  final start = offset.clamp(0, rows.length);
  final end = (start + limit).clamp(start, rows.length);
  return rows.sublist(start, end);
}

/// Short title for a cluster (graph topic) change in Incoming: the topics
/// themselves, joined the way they change (`chat + thesis`, `ai → llm`,
/// `art → 3d-art, painting`). A merge names its result only when that is a
/// new name.
String clusterChangeTitle(Map<dynamic, dynamic> change) {
  List<String> names(Object? value) => [
    for (final label in value as List? ?? const []) '$label',
  ];
  final from = names(change['from']);
  final to = names(change['to']);
  return switch (change['kind']) {
    'rename' => '${from.join(', ')} → ${to.join(', ')}',
    'merge' =>
      to.every(from.contains)
          ? from.join(' + ')
          : '${from.join(' + ')} → ${to.join(', ')}',
    _ => '${from.join(', ')} → ${to.join(', ')}',
  };
}

/// One line under the title: what the change does, then up to four sample
/// tags of the topics it starts from (the topic names themselves left out),
/// so the user sees what the topics hold. Notes are never changed.
String clusterChangeSubtitle(
  Map<dynamic, dynamic> change,
  Map<String, List<String>>? snapshot,
) {
  final from = [
    for (final label in change['from'] as List? ?? const []) '$label',
  ];
  final samples = <String>[
    for (final label in from)
      for (final tag in snapshot?[label] ?? const <String>[])
        if (!from.contains(tag)) tag,
  ];
  final what = switch (change['kind']) {
    'rename' => 'Rename group',
    'merge' => 'Merge groups',
    _ => 'Split group',
  };
  if (samples.isEmpty) return what;
  final extra = samples.length > 4 ? ' +${samples.length - 4}' : '';
  return '$what · ${samples.take(4).join(', ')}$extra';
}

/// A "Fill info" draft written by the enrich worker for one entity page.
class FillDraft {
  const FillDraft({
    required this.item,
    required this.note,
    required this.title,
    this.properties = const {},
    this.sections = const {},
    this.sources = const [],
  });

  /// Decision item: draft id plus its generation time, so a later request for
  /// the same page is a new item.
  final String item;
  final String note, title;
  final Map<String, String> properties;
  final Map<String, String> sections;
  final List<String> sources;
}

Future<List<FillDraft>> loadFillDrafts(
  VaultStorage storage,
  Iterable<Decision> decisions, {
  VaultIndex? index,
  void Function()? onUnreadable,
}) async {
  final redirects = redirectMap([...decisions]);
  final decided = decisions
      .where((d) => d.source == 'fill')
      .map((d) => d.item)
      .toSet();
  final drafts = <FillDraft>[];
  try {
    for (final file in await storage.list(path: '_system/enrich/fill')) {
      if (file.isDirectory || !file.path.endsWith('.json')) continue;
      try {
        final data = jsonDecode(await storage.readText(file.path)) as Map;
        // `not_found`, `mismatch` or `skipped_private`: there is nothing to
        // add, and a card that asks nothing is not shown, on purpose. The
        // message after Fill info says that it may find nothing.
        if (data['status'] is String) continue;
        final note = data['note'];
        if (note is! String || !note.endsWith('.typ')) continue;
        final stem = file.path.split('/').last.replaceFirst('.json', '');
        final item = '$stem@${data['generated_at']}';
        if (decided.contains(item)) continue;
        Map<String, String> strings(Object? value) => {
          if (value is Map)
            for (final entry in value.entries)
              if (entry.value is String &&
                  (entry.value as String).trim().isNotEmpty)
                '${entry.key}': (entry.value as String).trim(),
        };
        drafts.add(
          FillDraft(
            item: item,
            note: _pageNow(note, index, redirects),
            title: data['title'] is String ? data['title'] as String : stem,
            properties: strings(data['properties']),
            sections: strings(data['sections']),
            sources: [
              for (final url in data['sources'] as List? ?? const [])
                if (url is String && RegExp(r'^https?://\S+$').hasMatch(url))
                  url,
            ],
          ),
        );
      } on FileSystemException {
        onUnreadable?.call();
      } catch (_) {
        // A damaged draft: the others still show.
      }
    }
  } on PathNotFoundException {
    // No drafts yet.
  } catch (_) {
    onUnreadable?.call();
  }
  return drafts;
}

/// Adds a draft to its page: header properties the page does not have yet
/// (existing values are never overwritten), then each section not already a
/// heading, then the sources.
String applyFillDraft(String source, FillDraft draft) {
  final existing = scanNote(draft.note, source).properties;
  var updated = source;
  for (final entry in draft.properties.entries) {
    if (!existing.containsKey(entry.key)) {
      updated = replaceNoteProperty(updated, entry.key, entry.value);
    }
  }
  final buffer = StringBuffer(updated.trimRight());
  bool has(String heading) => RegExp(
    '^==\\s+${RegExp.escape(heading)}\\s*\$',
    multiLine: true,
  ).hasMatch(updated);
  for (final entry in draft.sections.entries) {
    if (has(entry.key)) continue;
    buffer.write(
      '\n\n== ${escapeMarkup(entry.key)}\n\n${escapeMarkup(entry.value)}',
    );
  }
  // Older versions wrote the heading in Russian.
  if (draft.sources.isNotEmpty && !has('Sources') && !has('Источники')) {
    buffer.write('\n\n== Sources\n');
    for (final url in draft.sources) {
      buffer.write('\n- #link(${typstString(url)})');
    }
  }
  return '$buffer\n';
}
