/// Anthorum's ontology: classes (note kinds) with `is_a`, and slots (header
/// properties) with a value type, range and cardinality.
///
/// The core ships with the app. A field of application adds one JSON document
/// under [ontologyDir]; the legacy `kinds.json` is a bare `classes` map. Later
/// documents refine earlier ones key by key. Unknown keys are kept and ignored.
///
/// ```json
/// {"schema": 1, "id": "techlab",
///  "classes": {"lab": {"is_a": "place", "label": "Lab", "icon": "science",
///                      "fields": ["capacity"]}},
///  "slots": {"capacity": {"type": "number"},
///            "location": {"type": "entity", "range": "place",
///                         "domain": ["equipment"], "max": 1},
///            "status":   {"values": ["ok", "broken"], "domain": ["equipment"]}}}
/// ```
///
/// Slot `type` is `string` (default), `number`, `date`, `entity`, `boolean`,
/// `url` or `email`. A `domain` limits a slot to those classes and subclasses.
/// A dotted `class.slot` overrides the global slot for that class and its
/// descendants. `label` supplies a display name, `managed` marks managed
/// fields, and `options` suggests values without restricting them.
library;

import 'dart:convert';

import 'enrich_feedback.dart' show loadEnrichFeedback;
import 'link_resolver.dart';
import 'models.dart';
import 'storage.dart';

const ontologyDir = '_system/settings/ontology';

/// The built-in classes and their dialog fields, under the root `thing`. A
/// domain class with no closer core parent says `is_a: thing` to be linkable.
/// Kinds stay open: a kind that
/// is not listed here or in a domain document is still a valid kind.
const kCoreOntology = <String, Object?>{
  'schema': 1,
  'id': 'core',
  'classes': {
    'thing': <String, Object?>{},
    'person': {
      'is_a': 'thing',
      'fields': ['email', 'link'],
    },
    'organization': {
      'is_a': 'thing',
      'fields': ['email', 'address', 'link'],
    },
    'place': {
      'is_a': 'thing',
      'fields': ['address', 'link'],
    },
    // An app, program or online service (Nextcloud, TikTok, Ollama).
    'software': {
      'is_a': 'thing',
      'fields': ['link'],
    },
    'event': {
      'is_a': 'thing',
      'fields': ['link'],
    },
    'article': {
      'is_a': 'thing',
      'label': 'Article',
      'fields': [
        'status',
        'relevance',
        'rating',
        'finished',
        'url',
        'source',
        'author',
        'processed',
        'llm_provider',
        'llm_model',
        'extraction',
      ],
    },
    'screenshot': {
      'is_a': 'thing',
      'label': 'Screenshot',
      'fields': [
        'status',
        'relevance',
        'captured_at',
        'source_app',
        'original',
        'keywords',
        'duplicates',
        'category',
        'secondary',
        'tag_candidates',
        'artists',
        'city',
        'venue',
        'event_date',
      ],
    },
    'note': {'is_a': 'thing', 'label': 'Note'},
    'paper': {
      'is_a': 'thing',
      'label': 'Paper',
      'fields': ['citekey', 'doi', 'year', 'authors'],
    },
    'project': {
      'is_a': 'thing',
      'fields': ['link'],
    },
    'website': {
      'is_a': 'thing',
      'fields': ['link'],
    },
    'equipment': {
      'is_a': 'thing',
      'fields': ['location', 'serial', 'status'],
    },
    // News desk extension: records a news bot writes (owner set), decided
    // through the outbox (docs/modules/workers/news-desk.md).
    'news-item': {
      'is_a': 'thing',
      'label': 'News item',
      'fields': [
        'status',
        'source',
        'link',
        'reason',
        'drafted_at',
        'decided_at',
        'decided_from',
        'conflict',
      ],
    },
    'channel': {
      'is_a': 'thing',
      'label': 'Channel',
      'fields': [
        'status',
        'platform',
        'url',
        'source',
        'monitor',
        'archive',
        'competitor',
        'found_via',
        'found_by',
        'tags',
        'language',
        'place',
        'subscribers',
        'posts_per_week',
        'mention_rate',
        'last_post_at',
        'activity',
        'drafted',
        'published',
        'failures',
        'reason',
        'found_at',
      ],
    },
  },
  'slots': {
    'part_of': {'type': 'entity'},
    // Contact fields of person, organization, place and the like.
    'email': {'type': 'email'},
    'link': {'type': 'url'},
    'article.status': {
      'max': 1,
      'options': ['unread', 'skimmed', 'read', 'extracted', 'cited'],
    },
    'screenshot.status': {
      'max': 1,
      'options': ['inbox', 'kept', 'acted', 'archived'],
    },
    'relevance': {
      'domain': ['article', 'screenshot'],
      'max': 1,
      'options': ['high', 'medium', 'low'],
    },
    'rating': {
      'domain': ['article'],
    },
    'finished': {
      'domain': ['article'],
      'type': 'date',
    },
    'year': {
      'domain': ['paper'],
    },
    'authors': {
      'domain': ['paper'],
    },
    'article.url': {
      'domain': ['article'],
      'managed': true,
      'type': 'url',
      'label': 'Source link',
    },
    'source_url': {
      'domain': ['article'],
      'managed': true,
      'type': 'url',
    },
    'author': {
      'domain': ['article'],
      'managed': true,
    },
    'llm_provider': {
      'domain': ['article'],
      'managed': true,
    },
    'llm_model': {
      'domain': ['article'],
      'managed': true,
    },
    'extraction': {
      'domain': ['article'],
      'managed': true,
    },
    'processed': {
      'domain': ['article'],
      'managed': true,
      'type': 'date',
    },
    'captured_at': {
      'domain': ['screenshot'],
      'managed': true,
    },
    'source_app': {
      'domain': ['screenshot'],
      'managed': true,
    },
    'original': {
      'domain': ['screenshot'],
      'managed': true,
    },
    'keywords': {
      'domain': ['screenshot'],
      'managed': true,
    },
    'duplicates': {
      'domain': ['screenshot'],
      'managed': true,
    },
    'category': {
      'domain': ['screenshot'],
      'managed': true,
    },
    'secondary': {
      'domain': ['screenshot'],
      'managed': true,
    },
    'tag_candidates': {
      'domain': ['screenshot'],
      'managed': true,
    },
    'artists': {
      'domain': ['screenshot'],
      'managed': true,
    },
    'city': {
      'domain': ['screenshot'],
      'managed': true,
    },
    'venue': {
      'domain': ['screenshot'],
      'managed': true,
    },
    'event_date': {
      'domain': ['screenshot'],
      'managed': true,
    },
    'citekey': {
      'domain': ['paper'],
      'managed': true,
    },
    'doi': {
      'domain': ['paper'],
      'managed': true,
    },
    'duration_ms': {
      'domain': ['audio'],
      'managed': true,
      'type': 'number',
    },
    'news-item.status': {
      'max': 1,
      'options': ['pending', 'queued', 'published', 'skipped'],
    },
    'news-item.link': {'type': 'url'},
    'channel.status': {
      'max': 1,
      'options': [
        'found',
        'watching',
        'trial',
        'active',
        'disabled',
        'rejected',
      ],
    },
    'channel.platform': {
      'max': 1,
      'options': [
        'telegram',
        'site',
        'youtube',
        'instagram',
        'facebook',
        'tiktok',
        'x',
        'reddit',
      ],
    },
    'channel.found_by': {
      'max': 1,
      'options': ['cites', 'forward', 'peer link', 'tag search', 'manual'],
    },
    'channel.found_via': {'type': 'entity', 'range': 'channel', 'max': 1},
    'channel.url': {'type': 'url'},
    'channel.source': {'type': 'boolean', 'label': 'Source'},
    'channel.monitor': {'type': 'boolean'},
    'channel.archive': {'type': 'boolean'},
    'channel.competitor': {'type': 'boolean'},
    'channel.subscribers': {'type': 'number'},
    'channel.posts_per_week': {'type': 'number'},
    'channel.mention_rate': {'type': 'number'},
    'channel.last_post_at': {'type': 'date'},
    'channel.activity': {
      'max': 1,
      'managed': true,
      'options': ['active', 'quiet', 'dormant', 'failing', 'unknown'],
    },
    'channel.drafted': {'type': 'number', 'managed': true},
    'channel.published': {'type': 'number', 'managed': true},
    'channel.failures': {'type': 'number', 'managed': true},
    'channel.reason': {'managed': true},
    'channel.found_at': {'type': 'date', 'managed': true},
    'source': {'managed': true},
    'import_format': {'managed': true},
    'import_source_name': {'managed': true},
    'import_source_path': {'managed': true},
    'import_sha256': {'managed': true},
  },
};

class Ontology {
  /// Merges [documents] in order. Malformed parts are skipped, never thrown:
  /// a bad ontology must not stop a scan.
  Ontology(Iterable<Object?> documents) {
    for (final document in documents) {
      if (document is! Map) continue;
      _merge(_classes, document['classes'], lowerKeys: true);
      _merge(_slots, document['slots']);
    }
  }

  static final core = Ontology(const [kCoreOntology]);

  final _classes = <String, Map<String, Object?>>{};
  final _slots = <String, Map<String, Object?>>{};

  static void _merge(
    Map<String, Map<String, Object?>> into,
    Object? entries, {
    bool lowerKeys = false,
  }) {
    if (entries is! Map) return;
    entries.forEach((key, value) {
      if (key is! String || value is! Map) return;
      final name = lowerKeys ? key.trim().toLowerCase() : key.trim();
      (into[name] ??= {}).addAll(value.cast<String, Object?>());
    });
  }

  /// Every class with its merged definition (`is_a`, `label`, `icon`,
  /// `fields`), in the shape of the kind registry.
  Map<String, Map<String, Object?>> get classes => _classes;

  /// Whether a slot with this exact key is defined in any loaded document.
  bool hasSlot(String key) => _slots.containsKey(key);

  /// Whether [key] is a slot of type `entity`, globally or for any class
  /// (`<class>.<key>`): a claim does not carry its subject's kind.
  bool isEntitySlot(String key) => _slots.entries.any(
    (e) =>
        (e.key == key || e.key.endsWith('.$key')) &&
        e.value['type'] == 'entity',
  );

  /// The merged global slot definition, regardless of its domain.
  Map<String, Object?>? globalSlot(String key) => _slots[key];

  /// [kind] followed by its ancestors, nearest first. Stops on an `is_a` loop.
  List<String> lineage(String kind) {
    final chain = <String>[];
    Object? next = kind.trim().toLowerCase();
    while (next is String && next.isNotEmpty && !chain.contains(next)) {
      chain.add(next);
      final parent = _classes[next]?['is_a'];
      next = parent is String ? parent.trim().toLowerCase() : null;
    }
    return chain;
  }

  bool isA(String kind, String ancestor) =>
      lineage(kind).contains(ancestor.trim().toLowerCase());

  /// Header fields for [kind]: inherited ones first, then its own. Trimmed,
  /// lower-cased, deduped.
  List<String> fieldsFor(String kind) {
    final fields = <String>{};
    for (final name in lineage(kind).reversed) {
      final own = _classes[name]?['fields'];
      if (own is! List) continue;
      for (final field in own) {
        if (field is String && field.trim().isNotEmpty) {
          fields.add(field.trim().toLowerCase());
        }
      }
    }
    return fields.toList();
  }

  Map<String, Object?>? slotFor(String kind, String key) {
    for (final name in lineage(kind)) {
      final override = _slots['$name.$key'];
      if (override != null) return override;
    }
    final slot = _slots[key];
    final domain = slot?['domain'];
    if (domain is List && !domain.any((d) => d is String && isA(kind, d))) {
      return null;
    }
    return slot;
  }

  bool isManaged(String kind, String key) =>
      slotFor(kind, key)?['managed'] == true;

  static final _wikiLink = RegExp(r'\[\[([^\]|]+)');

  /// A property's values as trimmed strings. For an [entity] slot, `[[x]]`
  /// links are unwrapped, several per string.
  static List<String> slotValues(Object? raw, {bool entity = false}) => [
    for (final item in raw is List ? raw : [raw])
      if (item != null)
        if (entity && _wikiLink.hasMatch('$item'))
          ..._wikiLink.allMatches('$item').map((m) => m[1]!.trim())
        else if ('$item'.trim().isNotEmpty)
          '$item'.trim(),
  ];
  static final _isoDate = RegExp(r'^\d{4}-\d{2}-\d{2}');

  /// A day that exists: [DateTime.tryParse] turns 2026-02-31 into 3 March.
  static bool _isDate(String value) {
    final day = _isoDate.stringMatch(value);
    return day != null &&
        DateTime.tryParse(value) != null &&
        DateTime.parse('${day}T00:00:00Z').toIso8601String().startsWith(day);
  }

  /// A year or a month alone (ISO 8601 reduced precision): often all that is
  /// known of a birth, a death or an old document.
  static final _partialDate = RegExp(r'^\d{4}(-(0[1-9]|1[0-2]))?$');

  /// Facet violations of one note's [properties]; empty when it conforms.
  /// [kindOf] gives the kind of the note an entity reference resolves to, or
  /// null when it does not resolve.
  List<String> check(
    String kind,
    Map<String, Object?> properties,
    String? Function(String reference) kindOf,
  ) {
    final violations = <String>[];
    properties.forEach((key, raw) {
      final slot = slotFor(kind, key);
      if (slot == null) return;
      final type = slot['type'];
      final values = slotValues(raw, entity: type == 'entity');
      final max = slot['max'];
      if (max is int && values.length > max) {
        violations.add('"$key" has ${values.length} values, at most $max');
      }
      final allowed = slot['values'];
      final range = slot['range'];
      for (final value in values) {
        if (allowed is List && !allowed.contains(value)) {
          violations.add(
            '"$key": "$value" is not one of ${allowed.join(', ')}',
          );
        } else if (type == 'number' && num.tryParse(value) == null) {
          violations.add('"$key": "$value" is not a number');
        } else if (type == 'date' &&
            !_partialDate.hasMatch(value) &&
            !_isDate(value)) {
          violations.add('"$key": "$value" is not a date (YYYY-MM-DD)');
        } else if (type == 'entity' && range is String) {
          // An unresolved reference cannot be judged; broken links are
          // reported by the link pass.
          final target = kindOf(value);
          if (target != null && !isA(target, range)) {
            violations.add('"$key": "$value" is a $target, expected $range');
          }
        } else if (type == 'boolean' && value != 'true' && value != 'false') {
          violations.add('"$key": "$value" is not a boolean (true or false)');
        } else if (type == 'url' &&
            !RegExp(r'^https?://\S+$', caseSensitive: false).hasMatch(value)) {
          violations.add('"$key": "$value" is not a URL (http or https)');
        } else if (type == 'email' &&
            !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value)) {
          violations.add('"$key": "$value" is not an email address');
        }
      }
    });
    return violations;
  }
}

/// The core plus every `*.json` under [ontologyDir]; `domains` is those
/// documents without the core. An unreadable document becomes a problem
/// instead of failing the scan.
Future<({Ontology ontology, List<Object?> domains, List<PkmsProblem> problems})>
loadOntology(VaultStorage storage) async {
  final documents = <Object?>[];
  final problems = <PkmsProblem>[];
  final paths = <String>[];
  try {
    if (await storage.exists(ontologyDir)) {
      for (final entry in await storage.list(path: ontologyDir)) {
        if (!entry.isDirectory && entry.path.endsWith('.json')) {
          paths.add(entry.path);
        }
      }
    }
  } catch (error) {
    problems.add(
      PkmsProblem(
        code: 'ontology-file',
        severity: PkmsSeverity.warning,
        subject: ontologyDir,
        message: 'The folder with your kinds of pages could not be read.',
        detail: 'The folder can not be opened (${error.runtimeType}).',
      ),
    );
  }
  paths.sort();
  final userPath = '$ontologyDir/user.json';
  if (paths.remove(userPath)) paths.add(userPath);
  for (final path in paths) {
    try {
      final document = jsonDecode(await storage.readText(path));
      if (document is! Map || document['schema'] != 1) {
        throw const FormatException('expected an object with "schema": 1');
      }
      documents.add(document);
    } on FormatException catch (error) {
      problems.add(
        PkmsProblem(
          code: 'ontology-file',
          severity: PkmsSeverity.warning,
          subject: path,
          message: 'This ontology file could not be read.',
          detail: error.message,
        ),
      );
    } catch (error) {
      // Gone since it was listed, or not allowed to be read. Each storage
      // throws its own type for that.
      problems.add(
        PkmsProblem(
          code: 'ontology-file',
          severity: PkmsSeverity.warning,
          subject: path,
          message: 'This ontology file could not be read.',
          detail:
              'The file is gone or can not be opened (${error.runtimeType}).',
        ),
      );
    }
  }
  return (
    ontology: Ontology([kCoreOntology, ...documents]),
    domains: documents,
    problems: problems,
  );
}

/// Notes whose entity slot [slot] points at the note with [id], or at anything
/// inside it through `part_of`, transitively. "What equipment is in lab L,
/// including its rooms?" is `pointingInto(index, 'location', lab.id)`.
List<NoteRef> pointingInto(VaultIndex index, String slot, String id) {
  final children = childrenByParent(index.notes);
  final inside = <String>{};
  final queue = [id];
  while (queue.isNotEmpty) {
    final next = queue.removeLast();
    if (inside.add(next)) {
      queue.addAll([
        for (final child in children[next] ?? <NoteRef>[]) child.id,
      ]);
    }
  }
  final resolver = LinkResolver(index.notes);
  bool hits(String reference) {
    final resolved = resolver.resolve(reference);
    return resolved.status == LinkResolutionStatus.resolved &&
        inside.contains(index.notesByPath[resolved.path]?.id);
  }

  return [
    for (final note in index.notes)
      if (Ontology.slotValues(note.properties[slot], entity: true).any(hits))
        note,
  ];
}

/// Notes that link to a note through one link field, for its reverse side.
typedef IncomingRelation = ({String kind, String field, List<NoteRef> notes});

/// The notes that link to [note] through a link field (a slot of type
/// `entity`), grouped by the linking note's kind and the field. `part_of` is
/// left out: the page shows it as "Contains".
List<IncomingRelation> incomingRelations(
  VaultIndex index,
  NoteRef note,
  Ontology ontology,
) {
  final names = {
    for (final name in [note.title, ...note.aliases]) name.toLowerCase(),
  };
  final groups = <(String, String), List<NoteRef>>{};
  for (final path in index.backlinksByTarget[note.path] ?? <String>[]) {
    final source = index.notesByPath[path];
    if (source == null) continue;
    for (final property in source.properties.entries) {
      if (property.key == 'part_of' ||
          ontology.slotFor(source.kind, property.key)?['type'] != 'entity') {
        continue;
      }
      if (Ontology.slotValues(property.value, entity: true).any(
        (value) => value == note.id || names.contains(value.toLowerCase()),
      )) {
        (groups[(source.kind, property.key)] ??= []).add(source);
      }
    }
  }
  final relations = [
    for (final entry in groups.entries)
      (kind: entry.key.$1, field: entry.key.$2, notes: entry.value),
  ];
  for (final relation in relations) {
    relation.notes.sort(
      (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
    );
  }
  relations.sort((a, b) {
    final kind = a.kind.compareTo(b.kind);
    return kind != 0 ? kind : a.field.compareTo(b.field);
  });
  return relations;
}

/// One field of application as files: the "information blob" a small model can
/// be fitted or evaluated on, and the same content as OWL for Protégé.
///
/// - `<id>.ontology.json`: the domain document ([id] `core` is the built-in).
/// - `instances.jsonl`: every note whose kind is one of the domain's classes
///   or a subclass.
/// - `decisions.jsonl`: accept/reject ledger rows about those instances.
/// - `<id>.ttl`: classes, slots, instances and their resolved entity links.
///
/// [onlyClass] narrows the instances, and so the decisions, to one class and
/// its subclasses: `core` with `person` is the blob for a people model.
// ponytail: decisions carry the note path, not the sentence; join with the
// mentions files when a model needs the text.
Future<Map<String, String>> exportDomain(
  VaultStorage storage,
  VaultIndex index,
  String id, {
  String? onlyClass,
}) async {
  final loaded = await loadOntology(storage);
  final document = id == 'core'
      ? kCoreOntology
      : loaded.domains.cast<Map>().where((d) => d['id'] == id).firstOrNull;
  if (document == null) throw ArgumentError.value(id, 'id', 'No such domain');
  final ontology = loaded.ontology;
  final own = Ontology([document]);
  final instances = [
    for (final note in index.notes)
      if (ontology.lineage(note.kind).any(own.classes.containsKey) &&
          (onlyClass == null || ontology.isA(note.kind, onlyClass)))
        note,
  ]..sort((a, b) => a.id.compareTo(b.id));
  final ids = {for (final note in instances) note.id: note};
  String lines(Iterable<Object?> rows) =>
      rows.map((row) => '${jsonEncode(row)}\n').join();

  String iri(String space, String name) =>
      '<urn:tylog:$space#${Uri.encodeComponent(name)}>';
  final resolver = LinkResolver(index.notes);
  final ttl = StringBuffer()
    ..writeln('@prefix owl: <http://www.w3.org/2002/07/owl#> .')
    ..writeln('@prefix rdfs: <http://www.w3.org/2000/01/rdf-schema#> .')
    ..writeln('@prefix xsd: <http://www.w3.org/2001/XMLSchema#> .')
    ..writeln(
      '<urn:tylog:ontology:${Uri.encodeComponent(id)}> a owl:Ontology .',
    );
  final classes = {
    for (final name in own.classes.keys) ...ontology.lineage(name),
    for (final note in instances) ...ontology.lineage(note.kind),
  };
  for (final name in classes) {
    ttl.writeln('${iri('class', name)} a owl:Class .');
    final parent = ontology.lineage(name).skip(1).firstOrNull;
    if (parent != null) {
      ttl.writeln(
        '${iri('class', name)} rdfs:subClassOf ${iri('class', parent)} .',
      );
    }
  }
  final slots = {
    'part_of': const <String, Object?>{'type': 'entity'},
    ...own._slots,
  };
  slots.forEach((name, slot) {
    final subject = iri('slot', name);
    final entity = slot['type'] == 'entity';
    ttl.writeln(
      '$subject a ${entity ? 'owl:ObjectProperty' : 'owl:DatatypeProperty'} .',
    );
    final label = slot['label'];
    if (label is String && label.isNotEmpty) {
      ttl.writeln('$subject rdfs:label ${jsonEncode(label)} .');
    }
    if (slot['max'] == 1) ttl.writeln('$subject a owl:FunctionalProperty .');
    final range = entity
        ? (slot['range'] is String ? iri('class', '${slot['range']}') : null)
        : switch (slot['type']) {
            'number' => 'xsd:decimal',
            'boolean' => 'xsd:boolean',
            'url' => 'xsd:anyURI',
            'date' => 'xsd:dateTime',
            _ => 'xsd:string',
          };
    if (range != null) ttl.writeln('$subject rdfs:range $range .');
    // Several domains would mean their intersection in RDFS, so only a single
    // one is stated.
    final domain = slot['domain'];
    if (domain is List && domain.length == 1) {
      ttl.writeln('$subject rdfs:domain ${iri('class', '${domain.single}')} .');
    }
  });
  for (final note in instances) {
    final subject = iri('entity', note.id);
    ttl.writeln(
      '$subject a owl:NamedIndividual, '
      '${iri('class', note.kind.trim().toLowerCase())} ; '
      'rdfs:label ${jsonEncode(note.title)} .',
    );
    final links = {...note.properties, 'part_of': note.partOf};
    links.forEach((key, raw) {
      // A class's own slot (`equipment.location`) goes before the plain one.
      final name = [
        for (final kind in ontology.lineage(note.kind)) '$kind.$key',
        key,
      ].where(slots.containsKey).firstOrNull;
      if (name == null || slots[name]!['type'] != 'entity') return;
      for (final value in Ontology.slotValues(raw, entity: true)) {
        final resolved = resolver.resolve(value);
        final target = resolved.status == LinkResolutionStatus.resolved
            ? index.notesByPath[resolved.path]
            : null;
        if (target != null) {
          ttl.writeln(
            '$subject ${iri('slot', name)} ${iri('entity', target.id)} .',
          );
        }
      }
    });
  }

  return {
    '$id.ontology.json': const JsonEncoder.withIndent('  ').convert(document),
    'instances.jsonl': lines([
      for (final note in instances)
        {
          'id': note.id,
          'title': note.title,
          'kind': note.kind,
          'aliases': note.aliases,
          'part_of': note.partOf,
          'properties': note.properties,
        },
    ]),
    'decisions.jsonl': lines([
      for (final event in await loadEnrichFeedback(storage))
        if (ids[event.entity] case final note?)
          {...event.toJson(), 'kind': note.kind},
    ]),
    '$id.ttl': ttl.toString(),
  };
}
