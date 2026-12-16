import 'dart:convert';
import 'dart:io';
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

  /// The same terms with metadata from the current index entry.
  _SearchDocument withMetadata(NoteRef note) => _SearchDocument(
    id: note.id,
    path: path,
    title: note.title,
    kind: note.kind,
    tags: note.tags,
    aliases: note.aliases,
    termIds: termIds,
    termFrequencies: termFrequencies,
    overflowTermFrequencies: overflowTermFrequencies,
    fingerprint: fingerprint,
    contentHash: contentHash,
    fileKind: fileKind,
    status: status,
    snippet: snippet,
  );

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

  /// Loaded from a file built by an older index derivation: terms are still
  /// valid for the same note bytes, but title/kind/tags/aliases must be taken
  /// from the current index before the documents are trusted.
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
    _PackedTerms terms(String text) => _packTermPairs(
      _frequencies(text).map((term, count) => MapEntry(intern(term), count)),
    );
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
        documents[note.path] = previous!.derivedStale
            ? cached.withMetadata(note)
            : cached;
      } else {
        misses.add(note);
      }
    }
    final total = misses.length;
    final sources = <String, String>{};
    var done = 0;
    for (var i = 0; i < misses.length; i += _readConcurrency) {
      if (isCancelled?.call() ?? false) throw const IndexBuildCancelled();
      final end = i + _readConcurrency < misses.length
          ? i + _readConcurrency
          : misses.length;
      final slice = misses.sublist(i, end);
      final results = await Future.wait(
        slice.map((note) async {
          // A single unreadable file must not abort the whole search build —
          // skip it (it simply won't be searchable) rather than throwing.
          try {
            return MapEntry(note.path, await storage.readText(note.path));
          } catch (_) {
            return MapEntry(note.path, null);
          }
        }),
      );
      if (isCancelled?.call() ?? false) throw const IndexBuildCancelled();
      for (final result in results) {
        if (result.value != null) sources[result.key] = result.value!;
      }
      done += slice.length;
      onProgress?.call(done, total);
    }
    for (final note in misses) {
      final source = sources[note.path];
      if (source == null) continue;
      final packed = terms(
        '${note.id} ${note.title} ${note.aliases.join(' ')} ${note.tags.join(' ')} ${jsonEncode(note.properties)} $source',
      );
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
        fingerprint: note.fingerprint,
        contentHash: note.contentHash,
        snippet: _snippet(source),
      );
    }
    // Task and attachment docs derive entirely from notes, so when every note
    // came from the cache they are provably identical to `previous`'s — and
    // rebuilding them meant re-tokenising 3,725 task docs on every rebuild only
    // to throw the result away at the identity check below.
    if (previous != null && misses.isEmpty && !previous.derivedStale) {
      final previousNoteDocs = previous._documents.keys
          .where((key) => !_isDerivedKey(key))
          .length;
      // Same note docs, all served from cache: a deletion shows up here as a
      // smaller count and falls through to a full rebuild.
      if (documents.length == previousNoteDocs) return previous;
    }
    for (final task in vault.tasks) {
      final packed = terms(
        '${task.id} ${task.text} ${task.project ?? ''} ${task.status} '
        '${task.priority} ${task.tags.join(' ')} ${task.assignees.join(' ')} '
        '${jsonEncode(task.properties)}',
      );
      documents['task:${task.id}'] = _SearchDocument(
        id: task.id,
        path: task.notePath,
        title: task.text,
        kind: 'task',
        tags: task.tags,
        aliases: task.assignees,
        termIds: packed.ids,
        termFrequencies: packed.frequencies,
        overflowTermFrequencies: packed.overflow,
        status: task.status,
        snippet: task.due ?? task.recurrence,
      );
    }
    for (final note in vault.notes) {
      for (final attachment in note.attachments) {
        documents.putIfAbsent('attachment:${attachment.path}', () {
          final packed = terms(
            '${attachment.path} ${attachment.title ?? ''} ${note.title}',
          );
          return _SearchDocument(
            id: attachment.path,
            path: attachment.path,
            title: attachment.title ?? attachment.path.split('/').last,
            kind: 'file',
            tags: note.tags,
            aliases: const [],
            termIds: packed.ids,
            termFrequencies: packed.frequencies,
            overflowTermFrequencies: packed.overflow,
            fileKind: attachment.kind,
          );
        });
      }
    }
    // Every note doc came from the cache and the document set (tasks and
    // attachments derive from those same unchanged notes) has the same keys:
    // this build is byte-identical to `previous`, so hand the caller back the
    // same instance. The identity is the caller's signal that re-encoding and
    // re-writing the index file can be skipped, and it avoids rebuilding the
    // posting sets in the constructor.
    if (previous != null &&
        misses.isEmpty &&
        !previous.derivedStale &&
        documents.length == previous._documents.length &&
        documents.keys.every(previous._documents.containsKey)) {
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
