import 'dart:convert';

import 'package:tylog_core/tylog_core.dart';
import 'package:tylog_core/values.dart';

enum ReviewQueueType {
  mentions('Enrich mentions'),
  audio('Tasks and dates'),
  fill('Fill info'),
  ocr('OCR rows'),
  bookings('OpenLabTwin bookings'),
  health('Vault health'),
  heal('Repairs'),
  slm('Small models');

  const ReviewQueueType(this.label);
  final String label;
}

const reviewQueueTypes = ReviewQueueType.values;

/// Plain words for a health report code; an unknown code is returned as is (W67.D-2).
String healthCodeText(String code) => switch (code) {
  'plaintext-secret' => 'Looks like a password is written in this page',
  'missing-note-header' => 'No TyLog header, so the app cannot read this page',
  'auto-entities' =>
    'Contains an auto-generated entities block that should not be saved in the page',
  'articles-off' =>
    'Articles is off: links in your log are not fetched. Turn it on in Settings > AI.',
  'merge-residue' =>
    'Leftovers from an old merge: metadata lines shown as text, repeated titles',
  'unreadable' => 'File cannot be read (bad encoding or permissions)',
  'typst-compile-error' => 'Typst cannot compile this page',
  'metadata-fallback' => 'Page details could not be read',
  'metadata-query-failed' => 'Page details check failed',
  'invalid-note-id' => 'Page id is not valid',
  'invalid-metadata-envelope' || 'invalid-metadata-required-field' =>
    'Page header fields are wrong or missing',
  'missing-attachment' => 'A linked file or image is missing',
  'unsafe-attachment-path' => 'An attachment path points outside the vault',
  'unverified-note-metadata' => 'Page details not verified',
  'sync-conflict' => 'Sync conflict: two versions of this page',
  'ontology' || 'ontology-file' => 'Ontology file problem',
  'custom-typst-helper' => 'Custom Typst helper problem',
  'custom-typst-theme' => 'Custom Typst theme problem',
  'extension-note-kind' => 'Unknown extension page kind',
  'donor-skipped' ||
  'donor-publish-failed' ||
  'index-publish-held' => 'Index publish note',
  _ when code.startsWith('invalid-task-') =>
    'A task line has a bad id, status, date, priority or text',
  _ => code,
};

class HealthFinding {
  const HealthFinding(this.path, this.code, {this.format});
  final String path, code;

  /// A formatting mistake with the lines it covers and, maybe, its fix.
  final PageFormatFinding? format;

  String get label => format?.message ?? healthCodeText(code);
}

const kProtectedHealthReason = 'Protected folder (thesis): fix in Hermes';

/// Splits findings into open ones and those under a protected folder (W67.D-6).
({List<HealthFinding> open, List<HealthFinding> protected}) splitProtected(
  List<HealthFinding> findings,
) {
  final open = <HealthFinding>[];
  final protected = <HealthFinding>[];
  for (final finding in findings) {
    if (isHealProtectedPath(finding.path)) {
      protected.add(finding);
    } else {
      open.add(finding);
    }
  }
  return (open: open, protected: protected);
}

const _articlesOffMarker = '_system/enrich/articles-off.json';

Future<List<HealthFinding>> loadHealthFindings(VaultStorage storage) async {
  final findings = await _loadHealthReport(storage);
  try {
    if (await storage.exists(_articlesOffMarker)) {
      findings.add(const HealthFinding(_articlesOffMarker, 'articles-off'));
    }
  } catch (_) {}
  return findings;
}

Future<List<HealthFinding>> _loadHealthReport(VaultStorage storage) async {
  const root = '_system/health';
  if (!await storage.exists(root)) return [];
  final reports =
      (await storage.list(path: root))
          .where(
            (file) =>
                !file.isDirectory &&
                RegExp(
                  r'^_system/health/\d{4}-\d{2}-\d{2}\.json$',
                ).hasMatch(file.path),
          )
          .map((file) => file.path)
          .toList()
        ..sort();
  if (reports.isEmpty) return [];
  final report = jsonDecode(await storage.readText(reports.last)) as Map;
  final findings = <HealthFinding>[];
  final sources = <String, String?>{};
  for (final issue in report['issues'] as List) {
    if (issue is! Map || issue['path'] is! String || issue['code'] is! String) {
      continue;
    }
    final path = issue['path'] as String;
    final parts = path.split('/');
    if (parts.length < 2 ||
        parts.any(
          (part) =>
              part.isEmpty ||
              part == '.' ||
              part == '..' ||
              part.contains('\\'),
        ) ||
        !const {
          'daily',
          'notes',
          'projects',
          'articles',
          'screenshots',
          'ext',
        }.contains(parts.first) ||
        !path.endsWith('.typ')) {
      continue;
    }
    final code = issue['code'] as String;
    PageFormatFinding? format;
    if (issue['line'] is int &&
        issue['original'] is String &&
        issue['message'] is String &&
        (issue['fix'] == null || issue['fix'] is String)) {
      format = PageFormatFinding.fromJson(issue);
      // The report is up to a day old: drop what was fixed or edited since.
      final source = sources[path] ??= await _readOrNull(storage, path);
      if (source == null || !_stillThere(source, format)) continue;
    }
    if (format == null && code == 'typst-compile-error') {
      final source = sources[path] ??= await _readOrNull(storage, path);
      if (source != null) {
        format = (await loadModelFixes(storage, path, source)).firstOrNull;
      }
    }
    findings.add(HealthFinding(path, code, format: format));
  }
  return findings;
}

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

Future<String?> _readOrNull(VaultStorage storage, String path) async {
  try {
    return await storage.readText(path);
  } on Object {
    return null;
  }
}

bool _stillThere(String source, PageFormatFinding finding) {
  final lines = source.split('\n');
  final count = finding.original.split('\n').length;
  final start = finding.line - 1;
  return start >= 0 &&
      start + count <= lines.length &&
      lines.sublist(start, start + count).join('\n') == finding.original;
}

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
  if (summary != null) {
    return summary.ocr(
      storage,
      mounts,
      decisions,
      offset: offset,
      limit: limit,
    );
  }
  final decided = decisions
      .where(
        (d) =>
            d.source == 'ocr' &&
            (d.action == 'accepted' || d.action == 'rejected'),
      )
      .map((d) => d.item)
      .toSet();
  final result = <OcrReviewRow>[];
  for (final mount in mounts) {
    final root = 'ext/$mount';
    try {
      var template = mount;
      var created = '';
      try {
        final manifest =
            jsonDecode(await storage.readText('$root/manifest.json')) as Map;
        if (manifest['template_id'] is String) {
          template = manifest['template_id'] as String;
        }
        if (manifest['created'] is String) {
          created = manifest['created'] as String;
        }
      } catch (_) {}
      final text = await storage.readText('$root/rows.jsonl');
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
          final id = 'ocr:$mount:$hash';
          if (decided.contains(id)) continue;
          result.add(
            OcrReviewRow(
              id,
              template,
              created,
              fields.entries
                  .map((e) {
                    final field = e.value;
                    return '${e.key}: ${field is Map ? field['value'] : field}';
                  })
                  .join('\n'),
            ),
          );
        } catch (_) {}
      }
    } catch (_) {}
  }
  return _page(result, offset, limit);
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
    int offset = 0,
    int limit = 20,
  }) async {
    final rows = <AudioProposal>[];
    for (final (folder, source, prefix) in _actionSources) {
      try {
        for (final file in await storage.list(path: folder)) {
          if (file.isDirectory || !file.path.endsWith('.json')) continue;
          final cached = await _read(
            storage,
            file,
            () => <AudioProposal>[],
            parse: (text) =>
                _parseAudio(text, source: source, notePrefix: prefix),
          );
          rows.addAll(cached.audio);
        }
      } catch (_) {}
    }
    final decided = {
      for (final (_, source, _) in _actionSources)
        ..._decided(decisions, source).map((id) => (source, id)),
    };
    return _page(
      rows.where((row) => !decided.contains((row.source, row.id))).toList(),
      offset,
      limit,
    );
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
          () => <OcrReviewRow>[],
          parse: (text) => _parseOcr(text, mount, template, created),
        );
        rows.addAll(cached.ocr);
      } catch (_) {}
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
    VaultStorageEntry file,
    List<T> Function() empty, {
    List<T> Function(String text)? parse,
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
    final parsed = parse == null
        ? (file.path.endsWith('.json') ? _parseAudio(text) : empty())
        : parse(text);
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
            (item['text'] as String).trim().isNotEmpty)
          AudioProposal(
            item['id'] as String,
            note,
            item['text'] as String,
            item['kind'] == 'alias' || item['kind'] == 'tags'
                ? item['kind'] as String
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
  int offset = 0,
  int limit = 20,
  ActionableSidecarSummary? summary,
}) async {
  if (summary != null) {
    return summary.audio(storage, decisions, offset: offset, limit: limit);
  }
  return ActionableSidecarSummary().audio(
    storage,
    decisions,
    offset: offset,
    limit: limit,
  );
}

List<T> _page<T>(List<T> rows, int offset, int limit) {
  final start = offset.clamp(0, rows.length);
  final end = (start + limit.clamp(1, 100)).clamp(start, rows.length);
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
  final from = [for (final label in change['from'] as List? ?? const []) '$label'];
  final samples = <String>[
    for (final label in from)
      for (final tag in snapshot?[label] ?? const <String>[])
        if (!from.contains(tag)) tag,
  ];
  final what = switch (change['kind']) {
    'rename' => 'Rename graph topic',
    'merge' => 'Merge graph topics',
    _ => 'Split graph topic',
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
    this.status,
  });

  /// Decision item: draft id plus its generation time, so a later request for
  /// the same page is a new item.
  final String item;
  final String note, title;
  final Map<String, String> properties;
  final Map<String, String> sections;
  final List<String> sources;

  /// `not_found` or `mismatch` when there is nothing to add.
  final String? status;
}

Future<List<FillDraft>> loadFillDrafts(
  VaultStorage storage,
  Iterable<Decision> decisions,
) async {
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
            note: note,
            title: data['title'] is String ? data['title'] as String : stem,
            properties: strings(data['properties']),
            sections: strings(data['sections']),
            sources: [
              for (final url in data['sources'] as List? ?? const [])
                if (url is String && RegExp(r'^https?://\S+$').hasMatch(url))
                  url,
            ],
            status: data['status'] is String ? data['status'] as String : null,
          ),
        );
      } catch (_) {}
    }
  } catch (_) {}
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
  if (draft.sources.isNotEmpty && !has('Источники')) {
    buffer.write('\n\n== Источники\n');
    for (final url in draft.sources) {
      buffer.write('\n- #link(${typstString(url)})');
    }
  }
  return '$buffer\n';
}
