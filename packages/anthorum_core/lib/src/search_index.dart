import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'models.dart';
import 'scanner.dart';
import 'storage.dart';
import 'values.dart';

/// Why a keyword result matched; the strongest reason wins.
enum SearchMatch { id, title, alias, tag, text }

class PkmsSearchResult {
  const PkmsSearchResult({
    required this.id,
    required this.path,
    required this.title,
    required this.kind,
    required this.tags,
    required this.score,
    this.snippet,
    this.matchedIn,
    this.matchedAlias,
    this.textHits = 0,
  });

  final String id;
  final String path;
  final String title;
  final String kind;
  final List<String> tags;
  final int score;
  final String? snippet;
  final SearchMatch? matchedIn;
  final String? matchedAlias;
  final int textHits;
}

class _SearchDocument {
  const _SearchDocument({
    required this.id,
    required this.path,
    required this.title,
    required this.kind,
    required this.tags,
    required this.aliases,
    required this.termIds,
    required this.termFrequencies,
    this.overflowTermFrequencies,
    this.metadataKey,
    this.metadataTerms,
    this.fingerprint,
    this.contentHash,
    this.fileKind,
    this.status,
    this.snippet,
  });

  final String id;
  final String path;
  final String title;
  final String kind;
  final List<String> tags;
  final List<String> aliases;

  /// Frequencies keyed by the shared vocabulary id, packed by document.
  final Uint32List termIds;
  final Uint16List termFrequencies;
  final Map<int, int>? overflowTermFrequencies;

  /// [_stableKey] of everything this document takes from the vault index
  /// besides the note's text. The scanner can change it for the same bytes: a
  /// new synonym map, a changed Typst helper, a derive-only index bump. Null
  /// in documents written before 26 Dec 2026.
  final int? metadataKey;

  /// The part of the terms that came from a note's metadata, as pairs of term
  /// id and count, so that part can be replaced without reading the note.
  final Uint32List? metadataTerms;
  final String? fingerprint;

  /// Content hash of the note this document was built from.
  ///
  /// The cache key. `fingerprint` is mtime+size and cannot serve: the scanner
  /// deliberately re-stamps it on every warm note (`scanner.dart`, "re-stamp
  /// the cheap gate"), so after any mtime churn — a sync, a restored index —
  /// the scanner correctly reused every note via its content hash while this
  /// index missed on all of them and re-read, re-tokenised and re-posted the
  /// entire vault. That was the "warm scan that still burns ten minutes".
  final String? contentHash;
  final String? fileKind;
  final String? status;
  final String? snippet;

  /// The same text with the metadata of the current index entry, [metadata]
  /// being its terms. A document that does not know which of its terms were
  /// metadata only gains the new ones.
  _SearchDocument withMetadata(NoteRef note, int key, Map<int, int> metadata) {
    final counts = {
      for (var i = 0; i < termIds.length; i++)
        termIds[i]: overflowTermFrequencies?[termIds[i]] ?? termFrequencies[i],
    };
    final old = metadataTerms;
    if (old != null) {
      for (var i = 0; i < old.length; i += 2) {
        final left = (counts[old[i]] ?? 0) - old[i + 1];
        left > 0 ? counts[old[i]] = left : counts.remove(old[i]);
      }
    }
    metadata.forEach((term, count) {
      final now = counts[term] ?? 0;
      counts[term] = old != null ? now + count : math.max(now, count);
    });
    final packed = _packTermPairs(counts);
    return _SearchDocument(
      id: note.id,
      path: path,
      title: note.title,
      kind: note.kind,
      tags: note.tags,
      aliases: note.aliases,
      termIds: packed.ids,
      termFrequencies: packed.frequencies,
      overflowTermFrequencies: packed.overflow,
      metadataKey: key,
      metadataTerms: _pairs(metadata),
      fingerprint: fingerprint,
      contentHash: contentHash,
      fileKind: fileKind,
      status: status,
      snippet: snippet,
    );
  }

  /// Sum of [frequency] over [terms]; [marks] flags the same terms by
  /// vocabulary id. A short prefix ("a") matches thousands of words, and one
  /// binary search per word per document took 13 s on a 14,000-note vault,
  /// so a long term list walks this document's own terms instead.
  int frequencyOf(Set<int> terms, Uint8List marks) {
    if (terms.isEmpty) return 0;
    if (terms.length * 16 < termIds.length) {
      var sum = 0;
      for (final term in terms) {
        sum += frequency(term);
      }
      return sum;
    }
    final overflow = overflowTermFrequencies;
    var sum = 0;
    for (var i = 0; i < termIds.length; i++) {
      final term = termIds[i];
      if (term < marks.length && marks[term] != 0) {
        sum += overflow?[term] ?? termFrequencies[i];
      }
    }
    return sum;
  }

  int frequency(int term) {
    final overflow = overflowTermFrequencies?[term];
    if (overflow != null) return overflow;
    var low = 0;
    var high = termIds.length - 1;
    while (low <= high) {
      final middle = (low + high) ~/ 2;
      final value = termIds[middle];
      if (value == term) return termFrequencies[middle];
      if (value < term) {
        low = middle + 1;
      } else {
        high = middle - 1;
      }
    }
    return 0;
  }

  List<Object?> toJson(String key) => [
    key,
    id,
    path,
    title,
    kind,
    tags,
    aliases,
    {
      'ids': base64Encode(_typedBytes(termIds)),
      'frequencies': base64Encode(_typedBytes(termFrequencies)),
      if (overflowTermFrequencies != null)
        'overflow': [
          for (final entry in overflowTermFrequencies!.entries) entry.key,
          for (final entry in overflowTermFrequencies!.entries) entry.value,
        ],
    },
    fingerprint,
    contentHash,
    fileKind,
    status,
    snippet,
    metadataKey,
    if (metadataTerms case final terms?) base64Encode(_typedBytes(terms)),
  ];

  factory _SearchDocument.fromJson(
    Object value, {
    required int vocabularyLength,
  }) {
    final fields = (value as List).cast<Object?>();
    final packed = _decodeTermPairs(
      fields[7],
      vocabularyLength: vocabularyLength,
    );
    return _SearchDocument(
      id: fields[1] as String,
      path: fields[2] as String,
      title: fields[3] as String,
      kind: fields[4] as String,
      tags: stringList(fields[5]),
      aliases: stringList(fields[6]),
      termIds: packed.ids,
      termFrequencies: packed.frequencies,
      overflowTermFrequencies: packed.overflow,
      fingerprint: fields[8] as String?,
      contentHash: fields[9] as String?,
      fileKind: fields[10] as String?,
      status: fields[11] as String?,
      snippet: fields[12] as String?,
      metadataKey: fields.length > 13 ? fields[13] as int? : null,
      metadataTerms: fields.length > 14
          ? _decodeMetadataTerms(fields[14], vocabularyLength)
          : null,
    );
  }
}

Uint8List _typedBytes(TypedData value) =>
    Uint8List.view(value.buffer, value.offsetInBytes, value.lengthInBytes);

class _PackedTerms {
  const _PackedTerms(this.ids, this.frequencies, this.overflow);

  final Uint32List ids;
  final Uint16List frequencies;
  final Map<int, int>? overflow;
}

class PkmsSearchIndex {
  PkmsSearchIndex._(this._documents, this._vocabulary) {
    _rebuildVocabularySearch();
    _rebuildPackedPostings();
  }

  final Map<String, _SearchDocument> _documents;
  List<String> _vocabulary;

  /// Loaded from a file built by an older index derivation. The next build
  /// compares every document with the index anyway; this one makes it write the
  /// file again even when nothing differs.
  bool derivedStale = false;
  late Uint32List _vocabularyByName;
  List<String> _documentPaths = const [];
  Uint32List _postingStarts = Uint32List(0);
  List<int> _postingDocumentIds = const [];

  void _rebuildVocabularySearch() {
    final sorted = List<int>.generate(_vocabulary.length, (index) => index)
      ..sort((a, b) => _vocabulary[a].compareTo(_vocabulary[b]));
    _vocabularyByName = Uint32List.fromList(sorted);
  }

  /// Ids of every vocabulary word starting with [prefix], a range of the
  /// sorted vocabulary.
  Iterable<int> _vocabularyWithPrefix(String prefix) sync* {
    var low = 0;
    var high = _vocabularyByName.length;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (_vocabulary[_vocabularyByName[middle]].compareTo(prefix) < 0) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    for (var i = low; i < _vocabularyByName.length; i++) {
      final index = _vocabularyByName[i];
      if (!_vocabulary[index].startsWith(prefix)) break;
      yield index;
    }
  }

  void _rebuildPackedPostings() {
    _documentPaths = _documents.keys.toList(growable: false);
    final documentIds = <String, int>{
      for (var i = 0; i < _documentPaths.length; i++) _documentPaths[i]: i,
    };
    final counts = Uint32List(_vocabulary.length);
    for (final document in _documents.values) {
      for (final term in document.termIds) {
        counts[term]++;
      }
    }
    final starts = Uint32List(_vocabulary.length + 1);
    for (var i = 0; i < counts.length; i++) {
      starts[i + 1] = starts[i] + counts[i];
    }
    final List<int> postings = _documentPaths.length <= 0xffff
        ? Uint16List(starts.last)
        : Uint32List(starts.last);
    final next = Uint32List.fromList(starts.sublist(0, starts.length - 1));
    for (final entry in _documents.entries) {
      final documentId = documentIds[entry.key]!;
      for (final term in entry.value.termIds) {
        postings[next[term]++] = documentId;
      }
    }
    _postingStarts = starts;
    _postingDocumentIds = postings;
  }

  void _addPostings(int term, Set<int> target) {
    if (term < 0 || term >= _postingStarts.length - 1) return;
    for (var i = _postingStarts[term]; i < _postingStarts[term + 1]; i++) {
      target.add(_postingDocumentIds[i]);
    }
  }

  /// Lightweight, deterministic accounting for benchmark reports. This is a
  /// lower-bound estimate of retained Dart payload bytes, not VM heap usage.
  Map<String, int> get debugStats {
    int metadata = 0;
    int termPairs = 0;
    for (final document in _documents.values) {
      metadata +=
          _textBytes(document.id) +
          _textBytes(document.path) +
          _textBytes(document.title) +
          _textBytes(document.kind) +
          document.tags.fold<int>(0, (sum, value) => sum + _textBytes(value)) +
          document.aliases.fold<int>(
            0,
            (sum, value) => sum + _textBytes(value),
          ) +
          _textBytes(document.snippet);
      termPairs += document.termIds.length;
    }
    final int vocabularyBytes = _vocabulary.fold<int>(
      0,
      (sum, value) => sum + _textBytes(value),
    );
    final int compact = metadata + vocabularyBytes + termPairs * 12;
    final int legacy =
        metadata +
        vocabularyBytes +
        termPairs * 40 +
        _vocabulary.fold<int>(0, (sum, value) => sum + _textBytes(value));
    final postings = _postingDocumentIds.length;
    return {
      'notes': _documents.keys.where((key) => !_isDerivedKey(key)).length,
      'documents': _documents.length,
      'vocabulary': _vocabulary.length,
      'termPairs': termPairs,
      'postings': postings,
      'estimatedCompactBytes': compact,
      'estimatedLegacyBytes': legacy,
    };
  }

  static PkmsSearchIndex empty() => PkmsSearchIndex._({}, const []);

  void replaceWith(PkmsSearchIndex other) {
    _documents
      ..clear()
      ..addAll(other._documents);
    _vocabulary = other._vocabulary;
    _rebuildVocabularySearch();
    _rebuildPackedPostings();
  }

  static Future<PkmsSearchIndex> loadStorage(
    VaultStorage storage,
    String path,
  ) async {
    if (!await storage.exists(path)) return empty();
    try {
      final bytes = gzip.decode(await storage.readBytes(path));
      final json = jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;
      if (json['version'] != 5) return empty();
      // The *derivation* the documents were built from, not the file format.
      // A document is cached against its note's content hash, so a derive-only
      // index bump — which changes tags without touching a byte of any note —
      // left every search document holding pre-fold spellings forever, and
      // tag-filtered search silently disagreed with the index it came from.
      // `version: 2` cannot catch that: it describes the envelope.
      // A derive-only bump (tags/aliases rules changed, note bytes not) keeps
      // the documents but marks them stale: the next build refreshes their
      // metadata from the new index instead of re-reading every file (that
      // re-read left Search empty for ~5 min on the P30 after an upgrade).
      final stale = json['indexVersion'] != kVaultIndexVersion;
      final vocabulary = (json['vocabulary'] as List).cast<String>();
      final documents = <String, _SearchDocument>{};
      for (final value in (json['documents'] as List)) {
        final fields = (value as List).cast<Object?>();
        final document = _SearchDocument.fromJson(
          fields,
          vocabularyLength: vocabulary.length,
        );
        documents[fields[0] as String] = document;
        fields.fillRange(0, fields.length, null);
      }
      return PkmsSearchIndex._(documents, vocabulary)..derivedStale = stale;
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('Invalid packed search index');
    }
  }

  /// Task and attachment documents, which derive from notes rather than being
  /// keyed by note path.
  static bool _isDerivedKey(String key) =>
      key.startsWith('task:') || key.startsWith('attachment:');

  static const _readConcurrency = 16;

  static Future<PkmsSearchIndex> buildStorage(
    VaultStorage storage,
    VaultIndex vault, {
    PkmsSearchIndex? previous,
    void Function(int done, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final documents = <String, _SearchDocument>{};
    final vocabulary = <String, int>{
      for (var i = 0; i < (previous?._vocabulary.length ?? 0); i++)
        previous!._vocabulary[i]: i,
    };
    int intern(String term) =>
        vocabulary.putIfAbsent(term, () => vocabulary.length);
    Map<int, int> count(String text) =>
        _frequencies(text).map((term, n) => MapEntry(intern(term), n));
    // A task or attachment whose fields are the same keeps its document.
    void derived(
      String key,
      List<Object?> fields,
      String text,
      _SearchDocument Function(int metadataKey, _PackedTerms terms) build,
    ) {
      final metadataKey = _stableKey(jsonEncode(fields));
      final cached = previous?._documents[key];
      documents[key] = cached != null && cached.metadataKey == metadataKey
          ? cached
          : build(metadataKey, _packTermPairs(count(text)));
    }

    final misses = <NoteRef>[];
    for (final note in vault.notes) {
      final cached = previous?._documents[note.path];
      // Content hash first: it survives the mtime re-stamping that the scanner
      // does to every warm note, so a sync that only moved timestamps no longer
      // invalidates the whole corpus. Falls back to the fingerprint for
      // documents written before the hash was persisted.
      final hit =
          cached != null &&
          (cached.contentHash != null && note.contentHash != null
              ? cached.contentHash == note.contentHash
              : cached.fingerprint == note.fingerprint);
      if (hit) {
        // Same text, but the index may read it differently now.
        final key = _noteKey(note);
        documents[note.path] = cached.metadataKey == key
            ? cached
            : cached.withMetadata(note, key, count(_noteMetadata(note)));
      } else {
        misses.add(note);
      }
    }
    final total = misses.length;
    var done = 0;
    for (var i = 0; i < misses.length; i += _readConcurrency) {
      if (isCancelled?.call() ?? false) throw const IndexBuildCancelled();
      final slice = misses.sublist(
        i,
        math.min(i + _readConcurrency, misses.length),
      );
      final sources = await Future.wait(
        slice.map((note) async {
          // A single unreadable file must not abort the whole search build —
          // skip it (it simply won't be searchable) rather than throwing.
          try {
            return await storage.readText(note.path);
          } catch (_) {
            return null;
          }
        }),
      );
      if (isCancelled?.call() ?? false) throw const IndexBuildCancelled();
      // Counted batch by batch, so a cold build never holds every page's text.
      for (final (n, note) in slice.indexed) {
        final source = sources[n];
        if (source == null) continue;
        final metadata = count(_noteMetadata(note));
        final counts = count(source);
        metadata.forEach(
          (term, n) => counts.update(term, (m) => m + n, ifAbsent: () => n),
        );
        final packed = _packTermPairs(counts);
        documents[note.path] = _SearchDocument(
          id: note.id,
          path: note.path,
          title: note.title,
          kind: note.kind,
          tags: note.tags,
          aliases: note.aliases,
          termIds: packed.ids,
          termFrequencies: packed.frequencies,
          overflowTermFrequencies: packed.overflow,
          metadataKey: _noteKey(note),
          metadataTerms: _pairs(metadata),
          fingerprint: note.fingerprint,
          contentHash: note.contentHash,
          snippet: _snippet(source),
        );
      }
      done += slice.length;
      onProgress?.call(done, total);
    }
    for (final task in vault.tasks) {
      final text =
          '${task.id} ${task.text} ${task.project ?? ''} ${task.status} '
          '${task.priority} ${task.tags.join(' ')} ${task.assignees.join(' ')} '
          '${jsonEncode(task.properties)}';
      final snippet = task.due ?? task.recurrence;
      // With the page: two pages can each have a task with the same id.
      derived(
        'task:${task.notePath}#${task.id}',
        [text, task.text, task.tags, task.assignees, task.status, snippet],
        text,
        (key, terms) => _SearchDocument(
          id: task.id,
          path: task.notePath,
          title: task.text,
          kind: 'task',
          tags: task.tags,
          aliases: task.assignees,
          termIds: terms.ids,
          termFrequencies: terms.frequencies,
          overflowTermFrequencies: terms.overflow,
          metadataKey: key,
          status: task.status,
          snippet: snippet,
        ),
      );
    }
    final attached = <String>{};
    for (final note in vault.notes) {
      for (final attachment in note.attachments) {
        // The first page that shows a file gives it its words.
        if (!attached.add(attachment.path)) continue;
        derived(
          'attachment:${attachment.path}',
          [attachment.title, attachment.kind, note.title, note.tags],
          '${attachment.path} ${attachment.title ?? ''} ${note.title}',
          (key, terms) => _SearchDocument(
            id: attachment.path,
            path: attachment.path,
            title: attachment.title ?? attachment.path.split('/').last,
            kind: 'file',
            tags: note.tags,
            aliases: const [],
            termIds: terms.ids,
            termFrequencies: terms.frequencies,
            overflowTermFrequencies: terms.overflow,
            metadataKey: key,
            fileKind: attachment.kind,
          ),
        );
      }
    }
    // Every document is the one [previous] holds and none is gone, so hand the
    // caller back the same instance. The identity is the caller's signal that
    // re-encoding and re-writing the index file can be skipped, and it avoids
    // rebuilding the posting sets in the constructor.
    if (previous != null &&
        !previous.derivedStale &&
        documents.length == previous._documents.length &&
        documents.entries.every(
          (entry) => identical(previous._documents[entry.key], entry.value),
        )) {
      return previous;
    }
    return PkmsSearchIndex._(
      documents,
      vocabulary.keys.toList(growable: false),
    );
  }

  Future<void> saveStorage(VaultStorage storage, String path) async {
    final data = utf8.encode(
      jsonEncode({
        'version': 5,
        'indexVersion': kVaultIndexVersion,
        'vocabulary': _vocabulary,
        'documents': [
          for (final path in (_documents.keys.toList()..sort()))
            _documents[path]!.toJson(path),
        ],
      }),
    );
    await storage.writeBytes(path, gzip.encode(data));
  }

  /// Also searches the query's Cyrillic/Latin transliteration, so a Russian
  /// name finds notes that only hold its Latin spelling and vice versa.
  List<PkmsSearchResult> search(
    String query, {
    String? tag,
    String? fileKind,
    String? status,
    int limit = 50,
  }) {
    final seen = <String>{};
    final merged = <PkmsSearchResult>[];
    for (final variant in transliterationVariants(query)) {
      for (final r in _searchOne(
        variant,
        tag: tag,
        fileKind: fileKind,
        status: status,
        limit: limit,
      )) {
        if (seen.add('${r.id}|${r.path}')) merged.add(r);
      }
    }
    return merged.take(limit).toList();
  }

  List<PkmsSearchResult> _searchOne(
    String query, {
    String? tag,
    String? fileKind,
    String? status,
    int limit = 50,
  }) {
    final queryTokens = _tokens(query).toSet();
    final phraseTerms = <int>{
      for (final phrase in _numberPhrases(query))
        for (final term in _vocabularyWithPrefix(phrase))
          if (_vocabulary[term] == phrase) term,
    };
    // Every word a query token prefixes counts as a text hit, so a row found
    // through `lightstrip` for "lights" still says why it matched (1197).
    final terms = <int>{};
    Set<int> candidates;
    if (queryTokens.isEmpty) {
      candidates = {for (var i = 0; i < _documentPaths.length; i++) i};
    } else {
      final lists = queryTokens.map((token) {
        final values = <int>{};
        for (final term in _vocabularyWithPrefix(token)) {
          terms.add(term);
          _addPostings(term, values);
        }
        return values;
      }).toList();
      candidates = lists.any((values) => values.isEmpty)
          ? <int>{}
          : lists.skip(1).fold<Set<int>>({
              ...lists.first,
            }, (result, values) => result..retainAll(values));
    }
    final termMarks = Uint8List(terms.isEmpty ? 0 : _vocabulary.length);
    for (final term in terms) {
      termMarks[term] = 1;
    }
    final normalized = query.trim().toLowerCase();
    final results = <({PkmsSearchResult result, int tier, int phraseHits})>[];
    for (final documentId in candidates) {
      final path = _documentPaths[documentId];
      final document = _documents[path]!;
      if (tag != null && !document.tags.contains(tag)) continue;
      if (fileKind != null && document.fileKind != fileKind) continue;
      if (status != null && document.status != status) continue;
      final textHits = document.frequencyOf(terms, termMarks);
      final idMatch = document.id.toLowerCase() == normalized;
      final title = document.title.toLowerCase();
      final titleMatch =
          title == normalized ||
          title.startsWith(normalized) ||
          title.contains(normalized);
      String? exactAlias;
      String? matchingAlias;
      for (final alias in document.aliases) {
        if (alias.toLowerCase() == normalized) {
          exactAlias = alias;
          break;
        }
      }
      matchingAlias = exactAlias;
      if (matchingAlias == null) {
        for (final alias in document.aliases) {
          if (alias.toLowerCase().contains(normalized)) {
            matchingAlias = alias;
            break;
          }
        }
      }
      final tagMatch = document.tags.any(
        (value) => value.toLowerCase().contains(normalized),
      );
      // The reason follows the tier: an exact alias outranks a title that
      // only contains the query, so it is what the row says (W45.35).
      final matchedIn = idMatch
          ? SearchMatch.id
          : exactAlias != null && title != normalized
          ? SearchMatch.alias
          : titleMatch
          ? SearchMatch.title
          : matchingAlias != null
          ? SearchMatch.alias
          : tagMatch
          ? SearchMatch.tag
          : textHits > 0
          ? SearchMatch.text
          : null;
      final titleExact = title == normalized;
      final titlePrefix = title.startsWith(normalized);
      final titleContains = title.contains(normalized);
      final aliasContains = matchingAlias != null;
      final tier = idMatch
          ? 7
          : titleExact
          ? 6
          : exactAlias != null
          ? 5
          : titlePrefix
          ? 4
          : titleContains
          ? 3
          : aliasContains
          ? 2
          : 1;
      results.add((
        tier: tier,
        phraseHits: phraseTerms
            .where((term) => document.frequency(term) > 0)
            .length,
        result: PkmsSearchResult(
          id: document.id,
          path: document.path,
          title: document.title,
          kind: document.kind,
          tags: document.tags,
          score: textHits,
          snippet: document.snippet,
          matchedIn: matchedIn,
          matchedAlias: matchedIn == SearchMatch.alias ? matchingAlias : null,
          textHits: textHits,
        ),
      ));
    }
    results.sort((a, b) {
      final tier = b.tier.compareTo(a.tier);
      if (tier != 0) return tier;
      final phrases = b.phraseHits.compareTo(a.phraseHits);
      if (phrases != 0) return phrases;
      final hits = b.result.textHits.compareTo(a.result.textHits);
      return hits != 0 ? hits : a.result.title.compareTo(b.result.title);
    });
    return results.take(limit).map((entry) => entry.result).toList();
  }

  /// Prefix search over titles, ids, and aliases — used to power inline
  /// "@" mention autocomplete. Distinct from [search], which is a full-word
  /// index lookup: this matches on `startsWith`, case-insensitively, and
  /// ranks an exact title match above a title prefix above an alias/id
  /// prefix.
  List<PkmsSearchResult> searchPrefix(String prefix, {int limit = 8}) {
    final normalized = prefix.trim().toLowerCase();
    if (normalized.isEmpty) return const [];
    final results = <PkmsSearchResult>[];
    for (final document in _documents.values) {
      final title = document.title.toLowerCase();
      int score;
      SearchMatch matchedIn;
      String? matchedAlias;
      if (title == normalized) {
        score = 1000;
        matchedIn = SearchMatch.title;
      } else if (title.startsWith(normalized)) {
        score = 500;
        matchedIn = SearchMatch.title;
      } else if (document.id.toLowerCase().startsWith(normalized)) {
        score = 300;
        matchedIn = SearchMatch.id;
      } else if (document.aliases.any(
        (alias) => alias.toLowerCase().startsWith(normalized),
      )) {
        score = 300;
        matchedIn = SearchMatch.alias;
        matchedAlias = document.aliases.firstWhere(
          (alias) => alias.toLowerCase().startsWith(normalized),
        );
      } else {
        continue;
      }
      results.add(
        PkmsSearchResult(
          id: document.id,
          path: document.path,
          title: document.title,
          kind: document.kind,
          tags: document.tags,
          score: score,
          snippet: document.snippet,
          matchedIn: matchedIn,
          matchedAlias: matchedAlias,
        ),
      );
    }
    results.sort((a, b) {
      final score = b.score.compareTo(a.score);
      return score != 0 ? score : a.title.compareTo(b.title);
    });
    return results.take(limit).toList();
  }
}

/// The words a note's metadata adds to its text.
String _noteMetadata(NoteRef note) =>
    '${note.id} ${note.title} ${note.aliases.join(' ')} '
    '${note.tags.join(' ')} ${jsonEncode(note.properties)}';

int _noteKey(NoteRef note) => _stableKey(
  jsonEncode([
    note.id,
    note.title,
    note.kind,
    note.aliases,
    note.tags,
    note.properties,
  ]),
);

/// FNV-1a over the code units: the same in every run, unlike `hashCode`, and
/// cheap enough for every document of a warm build.
int _stableKey(String text) {
  var hash = 0xcbf29ce484222325;
  for (var i = 0; i < text.length; i++) {
    hash = (hash ^ text.codeUnitAt(i)) * 0x100000001b3;
  }
  return hash;
}

Uint32List _pairs(Map<int, int> counts) => Uint32List.fromList([
  for (final MapEntry(:key, :value) in counts.entries) ...[key, value],
]);

Uint32List _decodeMetadataTerms(Object? value, int vocabularyLength) {
  final pairs = _decodeUint32(value as String);
  if (pairs.length.isOdd) {
    throw const FormatException('Malformed search index metadata terms');
  }
  for (var i = 0; i < pairs.length; i += 2) {
    if (pairs[i] >= vocabularyLength) {
      throw const FormatException('Malformed search index metadata terms');
    }
  }
  return pairs;
}

String? _snippet(String source) {
  for (final line in source.split('\n')) {
    final value = line.trim();
    if (value.isEmpty || value.startsWith('#') || value.startsWith('=')) {
      continue;
    }
    return value.length > 120 ? '${value.substring(0, 120)}…' : value;
  }
  return null;
}

Map<String, int> _frequencies(String text) {
  final frequencies = <String, int>{};
  for (final term in _tokens(text)) {
    frequencies.update(term, (count) => count + 1, ifAbsent: () => 1);
  }
  for (final term in _numberPhrases(text)) {
    frequencies.update(term, (count) => count + 1, ifAbsent: () => 1);
  }
  return frequencies;
}

Iterable<String> _numberPhrases(String text) => RegExp(r'\d+(?:[-./:]\d+)+')
    .allMatches(text.toLowerCase())
    .map((match) => '~${match.group(0)!.replaceAll(RegExp(r'[-./:]'), '-')}');

Iterable<String> _tokens(String text) => RegExp(
  r'[\p{L}\p{N}]+',
  unicode: true,
).allMatches(text.toLowerCase()).map((match) => match.group(0)!);

_PackedTerms _packTermPairs(Map<int, int> terms) {
  final entries = terms.entries.toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  final ids = Uint32List(entries.length);
  final frequencies = Uint16List(entries.length);
  Map<int, int>? overflow;
  for (var i = 0; i < entries.length; i++) {
    final entry = entries[i];
    ids[i] = entry.key;
    if (entry.value > 0xffff) {
      (overflow ??= {})[entry.key] = entry.value;
      frequencies[i] = 0xffff;
    } else {
      frequencies[i] = entry.value;
    }
  }
  return _PackedTerms(ids, frequencies, overflow);
}

_PackedTerms _decodeTermPairs(Object? value, {required int vocabularyLength}) {
  if (value is Map) {
    final encoded = value.cast<String, Object?>();
    final overflowValue = encoded['overflow'];
    Map<int, int>? overflow;
    if (overflowValue != null) {
      if (overflowValue is! List || overflowValue.length.isOdd) {
        throw const FormatException('Malformed search index overflow');
      }
      final values = overflowValue.cast<Object?>();
      final midpoint = values.length ~/ 2;
      overflow = <int, int>{};
      for (var i = 0; i < midpoint; i++) {
        final key = values[i];
        final frequency = values[midpoint + i];
        if (key is! int ||
            frequency is! int ||
            key < 0 ||
            key >= vocabularyLength ||
            frequency <= 0xffff ||
            overflow.containsKey(key)) {
          throw const FormatException('Malformed search index overflow');
        }
        overflow[key] = frequency;
      }
    }
    final packed = _PackedTerms(
      _decodeUint32(encoded['ids'] as String),
      _decodeUint16(encoded['frequencies'] as String),
      overflow,
    );
    _validatePackedTerms(packed, vocabularyLength: vocabularyLength);
    return packed;
  }
  final values = (value as List).cast<Object?>();
  if (values.length.isOdd) {
    throw const FormatException('Malformed search index term pairs');
  }
  final midpoint = values.length ~/ 2;
  final terms = <int, int>{};
  for (var i = 0; i < midpoint; i++) {
    final id = values[i];
    final frequency = values[midpoint + i];
    if (id is! int || frequency is! int || terms.containsKey(id)) {
      throw const FormatException('Malformed search index term pairs');
    }
    terms[id] = frequency;
  }
  final packed = _packTermPairs(terms);
  _validatePackedTerms(packed, vocabularyLength: vocabularyLength);
  return packed;
}

void _validatePackedTerms(
  _PackedTerms packed, {
  required int vocabularyLength,
}) {
  if (packed.ids.length != packed.frequencies.length) {
    throw const FormatException('Mismatched search index term pairs');
  }
  final idIndexes = <int, int>{};
  var previous = -1;
  for (var i = 0; i < packed.ids.length; i++) {
    final id = packed.ids[i];
    if (id <= previous ||
        id >= vocabularyLength ||
        packed.frequencies[i] == 0) {
      throw const FormatException('Invalid search index term pair');
    }
    idIndexes[id] = i;
    previous = id;
  }
  for (final entry
      in packed.overflow?.entries ?? const <MapEntry<int, int>>[]) {
    final index = idIndexes[entry.key];
    if (index == null ||
        packed.frequencies[index] != 0xffff ||
        entry.value <= 0xffff) {
      throw const FormatException('Malformed search index overflow');
    }
  }
}

Uint32List _decodeUint32(String encoded) {
  final bytes = Uint8List.fromList(base64Decode(encoded));
  return Uint32List.view(bytes.buffer);
}

Uint16List _decodeUint16(String encoded) {
  final bytes = Uint8List.fromList(base64Decode(encoded));
  return Uint16List.view(bytes.buffer);
}

int _textBytes(String? value) => value == null ? 0 : utf8.encode(value).length;

const _cyrToLat = {
  'а': 'a', 'б': 'b', 'в': 'v', 'г': 'g', 'д': 'd', 'е': 'e', 'ё': 'yo',
  'ж': 'zh', 'з': 'z', 'и': 'i', 'й': 'y', 'к': 'k', 'л': 'l', 'м': 'm',
  'н': 'n', 'о': 'o', 'п': 'p', 'р': 'r', 'с': 's', 'т': 't', 'у': 'u',
  'ф': 'f', 'х': 'kh', 'ц': 'ts', 'ч': 'ch', 'ш': 'sh', 'щ': 'shch',
  'ъ': '', 'ы': 'y', 'ь': '', 'э': 'e', 'ю': 'yu', 'я': 'ya', //
};

const _latToCyr = [
  ('shch', 'щ'), ('zh', 'ж'), ('kh', 'х'), ('ts', 'ц'), ('ch', 'ч'),
  ('sh', 'ш'), ('yu', 'ю'), ('ya', 'я'), ('yo', 'ё'), ('a', 'а'),
  ('b', 'б'), ('c', 'к'), ('d', 'д'), ('e', 'е'), ('f', 'ф'), ('g', 'г'),
  ('h', 'х'), ('i', 'и'), ('j', 'дж'), ('k', 'к'), ('l', 'л'), ('m', 'м'),
  ('n', 'н'), ('o', 'о'), ('p', 'п'), ('q', 'к'), ('r', 'р'), ('s', 'с'),
  ('t', 'т'), ('u', 'у'), ('v', 'в'), ('w', 'в'), ('x', 'кс'), ('y', 'й'),
  ('z', 'з'), //
];

String _cyrillicToLatin(String text) {
  final out = StringBuffer();
  final lower = text.toLowerCase();
  final letter = RegExp(r'\p{L}', unicode: true);
  for (var i = 0; i < lower.length; i++) {
    final ch = lower[i];
    final atWordEnd = i + 1 >= lower.length || !letter.hasMatch(lower[i + 1]);
    if (ch == 'й' && i > 0 && lower[i - 1] == 'и' && atWordEnd) {
      // "ий" at word end is "y": drop the "i" already written.
      final written = out.toString();
      out
        ..clear()
        ..write(written.substring(0, written.length - 1))
        ..write('y');
      continue;
    }
    out.write(_cyrToLat[ch] ?? ch);
  }
  return out.toString();
}

String _latinToCyrillic(String text) {
  final lower = text.toLowerCase();
  final letter = RegExp(r'\p{L}', unicode: true);
  final out = StringBuffer();
  var i = 0;
  while (i < lower.length) {
    var matched = false;
    for (final (lat, cyr) in _latToCyr) {
      if (!lower.startsWith(lat, i)) continue;
      final atWordEnd =
          i + lat.length >= lower.length ||
          !letter.hasMatch(lower[i + lat.length]);
      out.write(lat == 'y' && atWordEnd ? 'ий' : cyr);
      i += lat.length;
      matched = true;
      break;
    }
    if (!matched) out.write(lower[i++]);
  }
  return out.toString();
}

/// The query plus its other-script spelling (practical ru scheme), original
/// first, without duplicates.
List<String> transliterationVariants(String query) {
  final variants = <String>{query};
  if (RegExp(r'[а-яёА-ЯЁ]').hasMatch(query)) {
    variants.add(_cyrillicToLatin(query));
  }
  if (RegExp(r'[a-zA-Z]').hasMatch(query)) {
    variants.add(_latinToCyrillic(query));
  }
  return variants.toList();
}

/// The lowercased forms of [query] a plain substring filter should try: the
/// query itself and its Cyrillic/Latin transliteration (W64.55). Empty list
/// for a blank query, which matches everything.
List<String> queryNeedles(String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return const [];
  return {for (final v in transliterationVariants(q)) v.toLowerCase()}.toList();
}

/// Whether [text] contains any of [needles] (from [queryNeedles]),
/// case-insensitively. No needles = match.
bool containsAnyNeedle(String text, List<String> needles) {
  if (needles.isEmpty) return true;
  final t = text.toLowerCase();
  return needles.any(t.contains);
}
