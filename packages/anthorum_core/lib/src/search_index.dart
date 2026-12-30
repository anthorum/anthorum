import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'models.dart';
import 'query_needles.dart';
import 'scanner.dart';
import 'storage.dart';
import 'values.dart';

export 'query_needles.dart';

/// Why a result matched; the strongest reason wins. The last two may not be the
/// answer: the page holds only a part of the words, or is only close in meaning.
enum SearchMatch { id, title, alias, tag, text, someWords, meaning }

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
  _SearchDocument({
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

  /// [title] as a question is compared with it; made at the first search.
  late final String foldedTitle = foldSearch(title);
  final String kind;
  final List<String> tags;
  final List<String> aliases;

  /// The same for the id, the aliases and the tags: folding them again for
  /// every question took most of the time of a short one.
  late final String foldedId = foldSearch(id);
  late final List<String> foldedAliases = [
    for (final alias in aliases) foldSearch(alias),
  ];
  late final List<String> foldedTags = [
    for (final tag in tags) foldSearch(tag),
  ];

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

  /// All words of this document, repeats included.
  int get length {
    final overflow = overflowTermFrequencies;
    var sum = 0;
    for (var i = 0; i < termIds.length; i++) {
      sum += overflow?[termIds[i]] ?? termFrequencies[i];
    }
    return sum;
  }

  /// The same document with its words renumbered: [ids] holds the new id of
  /// each old one, and words that became the same are counted together.
  _SearchDocument renumbered(Uint32List ids) {
    final counts = <int, int>{};
    for (var i = 0; i < termIds.length; i++) {
      final n = overflowTermFrequencies?[termIds[i]] ?? termFrequencies[i];
      counts.update(ids[termIds[i]], (m) => m + n, ifAbsent: () => n);
    }
    final metadata = <int, int>{};
    final old = metadataTerms ?? Uint32List(0);
    for (var i = 0; i < old.length; i += 2) {
      metadata.update(
        ids[old[i]],
        (m) => m + old[i + 1],
        ifAbsent: () => old[i + 1],
      );
    }
    final packed = _packTermPairs(counts);
    return _SearchDocument(
      id: id,
      path: path,
      title: title,
      kind: kind,
      tags: tags,
      aliases: aliases,
      termIds: packed.ids,
      termFrequencies: packed.frequencies,
      overflowTermFrequencies: packed.overflow,
      metadataKey: metadataKey,
      metadataTerms: metadataTerms == null ? null : _pairs(metadata),
      fingerprint: fingerprint,
      contentHash: contentHash,
      fileKind: fileKind,
      status: status,
      snippet: snippet,
    );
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

typedef _Ranked = ({
  _SearchDocument document,
  int tier,
  int phraseHits,
  double relevance,
  int textHits,
});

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

  /// Words per document and on average: a long page must not win only because
  /// it holds more of everything.
  Uint32List _documentLengths = Uint32List(0);
  double _averageLength = 0;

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
    final lengths = Uint32List(_documentPaths.length);
    var words = 0;
    var at = 0;
    for (final document in _documents.values) {
      for (final term in document.termIds) {
        counts[term]++;
      }
      words += lengths[at++] = document.length;
    }
    _documentLengths = lengths;
    _averageLength = lengths.isEmpty ? 0 : words / lengths.length;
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

  /// The file format. 6: words without accents ([foldSearch]) and the words of
  /// the file name. 7: й counts as и. Older files are converted when loaded.
  static const _version = 7;

  /// Whether [loadStorage] can use a file of this format [version].
  static bool canLoad(Object? version) =>
      version == _version || version == 6 || version == 5;

  /// Pages of [vault] that this index does not hold: they could not be read.
  List<String> missingPages(VaultIndex vault) => [
    for (final note in vault.notes)
      if (!_documents.containsKey(note.path)) note.path,
  ];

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
      final version = json['version'];
      if (!canLoad(version)) return empty();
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
      var vocabulary = (json['vocabulary'] as List).cast<String>();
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
      if (version != _version) {
        // The words are folded here, so no page is read again: that took
        // minutes on a phone. The next build adds the file names (version 5).
        final folded = <String, int>{};
        final ids = Uint32List.fromList([
          for (final word in vocabulary)
            folded.putIfAbsent(foldSearch(word), () => folded.length),
        ]);
        vocabulary = folded.keys.toList(growable: false);
        documents.updateAll((_, document) => document.renumbered(ids));
      }
      return PkmsSearchIndex._(documents, vocabulary)
        ..derivedStale = stale || version != _version;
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
        'version': _version,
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
  ///
  /// With [someWords] the best pages that hold a part of the words follow
  /// ([SearchMatch.someWords]), so that a whole question finds its page too.
  List<PkmsSearchResult> search(
    String query, {
    String? tag,
    String? fileKind,
    String? status,
    int limit = 50,
    bool someWords = false,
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
    // One word: another ending of it only helps when the word itself is
    // nowhere, and while it is typed it would add half the vault.
    if (someWords && (merged.isEmpty || _tokens(query).toSet().length > 1)) {
      final paths = {for (final hit in merged) hit.path};
      merged.addAll(
        _someWords(
          query,
          // Beside pages with every word only those with most of them.
          atLeast: merged.isEmpty ? 0 : 0.5,
          accepts: (document) =>
              !paths.contains(document.path) &&
              (tag == null || document.tags.contains(tag)) &&
              (fileKind == null || document.fileKind == fileKind) &&
              (status == null || document.status == status),
        ),
      );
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
    final perToken = <({Uint8List marks, Set<int> terms, double weight})>[];
    // Marks per document, not sets: one letter begins thousands of words
    // and so walks millions of postings.
    final List<int> candidates;
    if (queryTokens.isEmpty) {
      candidates = List.generate(_documentPaths.length, (i) => i);
    } else {
      final found = Uint16List(_documentPaths.length);
      for (final token in queryTokens) {
        final has = Uint8List(_documentPaths.length);
        var count = 0;
        final own = _vocabularyWithPrefix(token).toSet();
        final marks = Uint8List(_vocabulary.length);
        for (final term in own) {
          marks[term] = 1;
          for (
            var i = _postingStarts[term];
            i < _postingStarts[term + 1];
            i++
          ) {
            final document = _postingDocumentIds[i];
            if (has[document] == 0) {
              has[document] = 1;
              found[document]++;
              count++;
            }
          }
        }
        terms.addAll(own);
        perToken.add((
          marks: marks,
          terms: own,
          weight: math.log(
            1 + (_documentPaths.length - count + 0.5) / (count + 0.5),
          ),
        ));
      }
      candidates = [
        for (var i = 0; i < found.length; i++)
          if (found[i] == queryTokens.length) i,
      ];
    }
    final termMarks = Uint8List(terms.isEmpty ? 0 : _vocabulary.length);
    for (final term in terms) {
      termMarks[term] = 1;
    }
    final normalized = foldSearch(query.trim());
    // Ranked first, and only the rows that are shown are built: the empty
    // question and a single letter rank every entry of the vault.
    final ranked = <_Ranked>[];
    for (final documentId in candidates) {
      final document = _documents[_documentPaths[documentId]]!;
      if (tag != null && !document.tags.contains(tag)) continue;
      if (fileKind != null && document.fileKind != fileKind) continue;
      if (status != null && document.status != status) continue;
      final textHits = document.frequencyOf(terms, termMarks);
      final title = document.foldedTitle;
      final aliases = document.foldedAliases;
      final tier = document.foldedId == normalized
          ? 8
          : title == normalized
          ? 7
          : aliases.contains(normalized)
          ? 6
          : title.startsWith(normalized)
          ? 5
          : title.contains(normalized)
          ? 4
          : queryTokens.isNotEmpty && queryTokens.every(title.contains)
          ? 3
          : aliases.any((alias) => alias.contains(normalized))
          ? 2
          : 1;
      var phraseHits = 0;
      for (final term in phraseTerms) {
        if (document.frequency(term) > 0) phraseHits++;
      }
      ranked.add((
        document: document,
        tier: tier,
        phraseHits: phraseHits,
        relevance: _relevance(documentId, document, perToken, textHits),
        textHits: textHits,
      ));
    }
    int order(_Ranked a, _Ranked b) {
      final tier = b.tier.compareTo(a.tier);
      if (tier != 0) return tier;
      final phrases = b.phraseHits.compareTo(a.phraseHits);
      if (phrases != 0) return phrases;
      final relevance = b.relevance.compareTo(a.relevance);
      if (relevance != 0) return relevance;
      final title = a.document.title.compareTo(b.document.title);
      if (title != 0) return title;
      // Equal names: a fixed order, so the same question gives the same rows.
      final path = a.document.path.compareTo(b.document.path);
      return path != 0 ? path : a.document.id.compareTo(b.document.id);
    }

    // Only the first [limit] are wanted: most entries lose against the last
    // of those in one comparison, and the whole list is never sorted.
    if (limit > 0 && ranked.length > limit * 4) {
      final top = <_Ranked>[];
      for (final entry in ranked) {
        if (top.length == limit && order(entry, top.last) >= 0) continue;
        var low = 0, high = top.length;
        while (low < high) {
          final middle = (low + high) >> 1;
          order(entry, top[middle]) < 0 ? high = middle : low = middle + 1;
        }
        top.insert(low, entry);
        if (top.length > limit) top.removeLast();
      }
      ranked
        ..clear()
        ..addAll(top);
    } else {
      ranked.sort(order);
    }
    return [
      for (final entry in ranked.take(limit))
        _result(entry.document, entry.textHits, normalized, queryTokens),
    ];
  }

  /// The 20 best pages that hold some of the words of [query], one entry for
  /// each page. Rare words count most, and a page with more of them stands
  /// higher. [atLeast] is the part of the query a page must hold, from 0 to 1,
  /// a rare word being a bigger part than a common one.
  ///
  /// A longer word also matches with another ending: "лодка" finds "лодку".
  List<PkmsSearchResult> _someWords(
    String query, {
    required double atLeast,
    required bool Function(_SearchDocument document) accepts,
  }) {
    final best = <String, ({double score, _SearchDocument document})>{};
    for (final variant in transliterationVariants(query)) {
      final tokens = <({Uint8List marks, Set<int> terms, double weight})>[];
      final candidates = <int>{};
      var total = 0.0;
      for (final token in _tokens(variant).toSet()) {
        if (token.length < 2) continue;
        final terms = _vocabularyWithPrefix(_wordStart(token)).toSet();
        if (token.length < 4) {
          terms.removeWhere((term) => _vocabulary[term] != token);
        }
        final marks = Uint8List(_vocabulary.length);
        final has = <int>{};
        for (final term in terms) {
          marks[term] = 1;
          for (
            var i = _postingStarts[term];
            i < _postingStarts[term + 1];
            i++
          ) {
            has.add(_postingDocumentIds[i]);
          }
        }
        final weight = math.log(
          1 + (_documentPaths.length - has.length + 0.5) / (has.length + 0.5),
        );
        // A word that no page holds is a missing part of the query too.
        total += weight;
        if (has.isEmpty) continue;
        candidates.addAll(has);
        tokens.add((marks: marks, terms: terms, weight: weight));
      }
      if (total <= 0) continue;
      for (final id in candidates) {
        final document = _documents[_documentPaths[id]]!;
        if (!accepts(document)) continue;
        var found = 0.0, score = 0.0;
        for (final token in tokens) {
          final hits = document.frequencyOf(token.terms, token.marks);
          if (hits == 0) continue;
          found += token.weight;
          score += _tokenRelevance(id, token.weight, hits);
        }
        final share = found / total;
        if (share < atLeast) continue;
        score *= share;
        final known = best[document.path];
        if (known == null || score > known.score) {
          best[document.path] = (score: score, document: document);
        }
      }
    }
    final ranked = best.values.toList()
      ..sort((a, b) {
        final score = b.score.compareTo(a.score);
        return score != 0 ? score : a.document.path.compareTo(b.document.path);
      });
    return [
      for (final (score: _, :document) in ranked.take(20))
        PkmsSearchResult(
          id: document.id,
          path: document.path,
          title: document.title,
          kind: document.kind,
          tags: document.tags,
          score: 0,
          snippet: document.snippet,
          matchedIn: SearchMatch.someWords,
        ),
    ];
  }

  /// The row for [document], with the reason it was found.
  PkmsSearchResult _result(
    _SearchDocument document,
    int textHits,
    String normalized,
    Set<String> queryTokens,
  ) {
    final title = document.foldedTitle;
    final titleMatch =
        title.contains(normalized) ||
        queryTokens.isNotEmpty && queryTokens.every(title.contains);
    final folded = document.foldedAliases;
    final exact = folded.indexOf(normalized);
    final alias = exact >= 0
        ? exact
        : folded.indexWhere((alias) => alias.contains(normalized));
    // The reason follows the tier: an exact alias outranks a title that
    // only contains the query, so it is what the row says (W45.35).
    final matchedIn = document.foldedId == normalized
        ? SearchMatch.id
        : exact >= 0 && title != normalized
        ? SearchMatch.alias
        : titleMatch
        ? SearchMatch.title
        : alias >= 0
        ? SearchMatch.alias
        : document.foldedTags.any((value) => value.contains(normalized))
        ? SearchMatch.tag
        : textHits > 0
        ? SearchMatch.text
        : null;
    return PkmsSearchResult(
      id: document.id,
      path: document.path,
      title: document.title,
      kind: document.kind,
      tags: document.tags,
      score: textHits,
      snippet: document.snippet,
      matchedIn: matchedIn,
      matchedAlias: matchedIn == SearchMatch.alias
          ? document.aliases[alias]
          : null,
      textHits: textHits,
    );
  }

  /// BM25 with its usual constants: a rare word counts more than a common one,
  /// the tenth repeat less than the first, and a long page needs more hits.
  double _relevance(
    int documentId,
    _SearchDocument document,
    List<({Uint8List marks, Set<int> terms, double weight})> tokens,
    int textHits,
  ) {
    var sum = 0.0;
    for (final token in tokens) {
      // One word asked for: its hits are the ones already counted.
      final hits = tokens.length == 1
          ? textHits
          : document.frequencyOf(token.terms, token.marks);
      sum += _tokenRelevance(documentId, token.weight, hits);
    }
    return sum;
  }

  double _tokenRelevance(int documentId, double weight, int hits) {
    const k = 1.2, b = 0.75;
    if (_averageLength == 0) return 0;
    final length =
        k * (1 - b + b * _documentLengths[documentId] / _averageLength);
    return weight * hits * (k + 1) / (hits + length);
  }
}

/// [word] without the ending that Russian, Portuguese and English change.
String _wordStart(String word) => word.length >= 7
    ? word.substring(0, word.length - 2)
    : word.length >= 5
    ? word.substring(0, word.length - 1)
    : word;

/// The words a note's metadata adds to its text.
String _noteMetadata(NoteRef note) {
  final text =
      '${note.id} ${note.title} ${note.aliases.join(' ')} '
      '${note.tags.join(' ')} ${jsonEncode(note.properties)}';
  final known = _tokens(text).toSet();
  return '$text ${_pathWords(note.path).where((w) => !known.contains(w)).join(' ')}';
}

/// The words of a page's file name and folders. Not the first folder
/// (`notes/`, `daily/`), which would make every page match "notes", and not
/// the year and month folders.
Iterable<String> _pathWords(String path) {
  final parts = path.replaceFirst(RegExp(r'\.typ$'), '').split('/');
  return {
    for (final (i, part) in parts.indexed)
      if (i == parts.length - 1 || i > 0 && int.tryParse(part) == null)
        ..._tokens(part),
  };
}

int _noteKey(NoteRef note) => _stableKey(
  jsonEncode([
    // Changes when [_noteMetadata] takes in something new.
    'path',
    note.path,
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
  final written = <String, int>{};
  for (final word in _words(text)) {
    written.update(word, (count) => count + 1, ifAbsent: () => 1);
  }
  final frequencies = <String, int>{};
  // Each word is folded once, however often it occurs.
  written.forEach((word, n) {
    final term = foldSearch(word);
    if (term.isEmpty) return;
    frequencies.update(term, (count) => count + n, ifAbsent: () => n);
  });
  for (final term in _numberPhrases(text)) {
    frequencies.update(term, (count) => count + 1, ifAbsent: () => 1);
  }
  return frequencies;
}

Iterable<String> _numberPhrases(String text) => RegExp(r'\d+(?:[-./:]\d+)+')
    .allMatches(text.toLowerCase())
    .map((match) => '~${match.group(0)!.replaceAll(RegExp(r'[-./:]'), '-')}');

Iterable<String> _words(String text) =>
    _word.allMatches(text.toLowerCase()).map((match) => match.group(0)!);

final _word = RegExp(r'[\p{L}\p{N}\u0300-\u036f]+', unicode: true);

/// The different words of [text] as the search index keeps them.
Set<String> searchWords(String text) => _tokens(text).toSet();

Iterable<String> _tokens(String text) =>
    _words(text).map(foldSearch).where((word) => word.isNotEmpty);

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
