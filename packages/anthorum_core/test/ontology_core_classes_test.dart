import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  final ontology = Ontology.core;
  String? kindOf(String ref) => null;

  test('core classes and fields', () {
    for (final kind in ['article', 'screenshot', 'note', 'paper']) {
      expect(ontology.classes, contains(kind));
      expect(ontology.isA(kind, 'thing'), isTrue);
    }
    expect(ontology.fieldsFor('article'), [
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
    ]);
    expect(ontology.fieldsFor('screenshot'), [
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
    ]);
    expect(ontology.fieldsFor('paper'), ['citekey', 'doi', 'year', 'authors']);
    expect(ontology.fieldsFor('note'), isEmpty);
  });

  test('core managed fields', () {
    for (final field in [
      'url',
      'source',
      'author',
      'processed',
      'llm_provider',
      'llm_model',
      'extraction',
    ]) {
      expect(ontology.isManaged('article', field), isTrue, reason: field);
    }
    for (final field in [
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
    ]) {
      expect(ontology.isManaged('screenshot', field), isTrue, reason: field);
    }
    for (final field in ['citekey', 'doi']) {
      expect(ontology.isManaged('paper', field), isTrue, reason: field);
    }
    expect(ontology.isManaged('audio', 'duration_ms'), isTrue);
    for (final kind in ['person', 'note', 'article']) {
      for (final field in [
        'source',
        'import_format',
        'import_source_name',
        'import_source_path',
        'import_sha256',
      ]) {
        expect(ontology.isManaged(kind, field), isTrue, reason: '$kind.$field');
      }
    }
    for (final (kind, field) in [
      ('article', 'status'),
      ('article', 'relevance'),
      ('article', 'rating'),
      ('article', 'finished'),
      ('screenshot', 'status'),
      ('screenshot', 'relevance'),
      ('paper', 'year'),
      ('paper', 'authors'),
      ('article', 'keywords'),
    ]) {
      expect(ontology.isManaged(kind, field), isFalse, reason: '$kind.$field');
    }
  });

  test('core slot types and options', () {
    expect(ontology.slotFor('article', 'url')?['type'], 'url');
    expect(ontology.slotFor('article', 'source_url')?['type'], 'url');
    expect(ontology.slotFor('article', 'processed')?['type'], 'date');
    expect(ontology.slotFor('article', 'finished')?['type'], 'date');
    expect(ontology.slotFor('audio', 'duration_ms')?['type'], 'number');
    for (final (kind, field) in [
      ('article', 'rating'),
      ('screenshot', 'event_date'),
      ('screenshot', 'captured_at'),
    ]) {
      expect(ontology.slotFor(kind, field), isNot(contains('type')));
    }
    expect(ontology.slotFor('article', 'status')?['options'], [
      'unread',
      'skimmed',
      'read',
      'extracted',
      'cited',
    ]);
    expect(ontology.slotFor('article', 'status')?['max'], 1);
    expect(ontology.slotFor('screenshot', 'status')?['options'], [
      'inbox',
      'kept',
      'acted',
      'archived',
    ]);
    expect(ontology.slotFor('article', 'relevance')?['options'], [
      'high',
      'medium',
      'low',
    ]);
    expect(ontology.slotFor('screenshot', 'relevance')?['options'], [
      'high',
      'medium',
      'low',
    ]);
    expect(ontology.slotFor('article', 'keywords'), isNull);
    expect(ontology.slotFor('person', 'status'), isNull);
  });

  test('core ontology validates real article and screenshot shapes', () {
    expect(
      ontology.check('article', {
        'status': 'weird',
        'rating': '4',
        'processed': '2026-11-02',
        'url': 'https://a.org/x',
        'finished': '2026-11-30',
      }, kindOf),
      isEmpty,
    );
    expect(
      ontology.check('screenshot', {
        'event_date': 'March 1',
        'status': 'inbox',
      }, kindOf),
      isEmpty,
    );
    expect(ontology.check('article', {'processed': 'yesterday'}, kindOf), [
      '"processed": "yesterday" is not a date (YYYY-MM-DD)',
    ]);
    expect(ontology.check('article', {'url': 'ftp://x'}, kindOf), hasLength(1));
  });

  test('user ontology is merged after every other document', () async {
    final root = await Directory.systemTemp.createTemp('tylog-core-ontology-');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    Future<void> writeOntology(String name, String label) => storage.writeText(
      '$ontologyDir/$name.json',
      jsonEncode({
        'schema': 1,
        'slots': {
          'k': {'label': label},
        },
      }),
    );

    await writeOntology('user', 'User');
    await writeOntology('zz', 'Z');
    expect(
      (await loadOntology(storage)).ontology.slotFor('x', 'k')?['label'],
      'User',
    );

    await storage.delete('$ontologyDir/zz.json');
    await writeOntology('a', 'A');
    expect(
      (await loadOntology(storage)).ontology.slotFor('x', 'k')?['label'],
      'User',
    );
  });
}
