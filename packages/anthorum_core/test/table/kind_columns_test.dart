import 'package:test/test.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef note(Map<String, Object?> properties) => NoteRef(
  id: 'a',
  path: 'notes/a.typ',
  title: 'A',
  outgoingLinks: const [],
  kind: 'gadget',
  properties: properties,
);

Ontology get gadgetOntology => Ontology([
  kCoreOntology,
  {
    'classes': {
      'gadget': {
        'is_a': 'thing',
        'fields': ['owner', 'price', 'bought', 'ok', 'tier', 'password'],
      },
    },
    'slots': {
      'price': {'type': 'number'},
      'bought': {'type': 'date'},
      'ok': {'type': 'boolean'},
      'tier': {
        'options': ['a', 'b'],
        'max': 1,
      },
      'owner': {'managed': true},
    },
  },
]);

void main() {
  test('the mark of a first page is no column', () {
    final names = columnsForKind(gadgetOntology, 'gadget', [
      note({firstPageField: true, 'colour': 'red'}),
    ]).map((c) => c.name);
    expect(names, contains('colour'));
    expect(names, isNot(contains(firstPageField)));
  });

  test(
    'a column without a slot label gets a readable title, name unchanged',
    () {
      final ontology = Ontology([
        kCoreOntology,
        {
          'classes': {
            'gadget': {
              'is_a': 'thing',
              'fields': ['llm_provider', 'email', 'owner'],
            },
          },
          'slots': {
            'owner': {'label': 'Owned by'},
          },
        },
      ]);
      final columns = columnsForKind(ontology, 'gadget', [
        note({'extra_key': 'x'}),
      ]);
      expect(columns.map((c) => c.name), [
        'llm_provider',
        'email',
        'owner',
        'extra_key',
      ]);
      expect(columns.map((c) => c.title), [
        'LLM provider',
        'Email',
        'Owned by',
        'Extra key',
      ]);
    },
  );

  test('key-equal labels use readable titles and real labels stay exact', () {
    final ontology = Ontology([
      kCoreOntology,
      {
        'classes': {
          'gadget': {
            'is_a': 'thing',
            'fields': ['phone', 'home_town', 'work_email', 'email'],
          },
        },
        'slots': {
          'phone': {'label': 'phone'},
          'home_town': {'label': 'home_town'},
          'work_email': {'label': 'Work e-mail'},
        },
      },
    ]);

    final columns = columnsForKind(ontology, 'gadget', []);
    expect(columns.map((column) => column.title), [
      'Phone',
      'Home town',
      'Work e-mail',
      'Email',
    ]);
  });

  group('looksSecretKey', () {
    test('detects password, secret, token, key, and leading login names', () {
      for (final key in [
        'password',
        'Password',
        'user_passwd',
        'PSWRD',
        'client_secret',
        'access_token',
        'tokens_used',
        'api_key',
        'apikey',
        'login',
        'login_name',
      ]) {
        expect(looksSecretKey(key), isTrue, reason: key);
      }
    });

    test('does not match ordinary names or login in the middle', () {
      for (final key in ['status', 'author', 'url', 'rating', 'blogin']) {
        expect(looksSecretKey(key), isFalse, reason: key);
      }
    });
  });

  group('columnsForKind', () {
    test('puts class fields first and maps their slot shapes', () {
      final columns = columnsForKind(gadgetOntology, 'gadget', []);
      expect(columns.map((column) => column.name), [
        'owner',
        'price',
        'bought',
        'ok',
        'tier',
      ]);
      expect(columns.map((column) => column.type), [
        ColumnType.text,
        ColumnType.number,
        ColumnType.date,
        ColumnType.checkbox,
        ColumnType.select,
      ]);
      expect(columns.last.options, ['a', 'b']);
      expect(columns.map((column) => column.readOnly), [
        true,
        false,
        false,
        false,
        false,
      ]);
    });

    test('adds sorted extra properties and infers list and scalar types', () {
      final columns = columnsForKind(gadgetOntology, 'gadget', [
        note({
          'zeta': '1',
          'alpha': 'x',
          'tags2': ['p', 'q'],
        }),
      ]);
      expect(columns.map((column) => column.name).skip(5), [
        'alpha',
        'tags2',
        'zeta',
      ]);
      expect(columns[5].type, ColumnType.text);
      expect(columns[6].type, ColumnType.multiSelect);
      expect(columns[7].type, ColumnType.number);
    });

    test('excludes secret, part_of, duplicate, map, and null properties', () {
      final columns = columnsForKind(gadgetOntology, 'gadget', [
        note({
          'part_of': 'x',
          'password': 'secret',
          'login_name': 'user',
          'api_key': 'key',
          'price': '2',
          'map': {'x': 1},
          'nothing': null,
        }),
      ]);
      expect(columns.map((column) => column.name), [
        'owner',
        'price',
        'bought',
        'ok',
        'tier',
      ]);
    });

    test('maps entity, list, select cardinality, range, and labels', () {
      final ontology = Ontology([
        {
          'classes': {
            'gadget': {
              'is_a': 'thing',
              'fields': ['org', 'members', 'tags2', 'tier'],
            },
          },
          'slots': {
            'org': {
              'type': 'entity',
              'range': 'organization',
              'max': 1,
              'label': 'Organization',
            },
            'members': {'type': 'entity', 'range': 'person'},
            'tags2': {
              'options': ['p', 'q'],
            },
            'tier': {
              'options': ['a', 'b'],
              'max': 1,
            },
          },
        },
      ]);
      final columns = columnsForKind(ontology, 'gadget', [
        note({
          'extra_list': ['a', 'b'],
        }),
      ]);
      final byName = {for (final column in columns) column.name: column};
      expect(byName['org']!.type, ColumnType.entity);
      expect(byName['org']!.range, 'organization');
      expect(byName['org']!.multiple, isFalse);
      expect(byName['org']!.label, 'Organization');
      expect(byName['org']!.title, 'Organization');
      expect(byName['members']!.type, ColumnType.entity);
      expect(byName['members']!.multiple, isTrue);
      expect(byName['tags2']!.type, ColumnType.multiSelect);
      expect(byName['tags2']!.multiple, isTrue);
      expect(byName['tags2']!.options, ['p', 'q']);
      expect(byName['tier']!.type, ColumnType.select);
      expect(byName['tier']!.multiple, isFalse);
      expect(byName['extra_list']!.multiple, isTrue);
    });

    test('returns empty without class fields or notes', () {
      expect(columnsForKind(Ontology([]), 'unknown', []), isEmpty);
    });

    // W55.T81 (device pass): contact fields look and behave as typed fields.
    test('core email and link are typed, an empty value is no problem', () {
      for (final kind in ['person', 'organization']) {
        final columns = columnsForKind(Ontology.core, kind, []);
        expect(
          columns.firstWhere((c) => c.name == 'email').type,
          ColumnType.email,
        );
        expect(
          columns.firstWhere((c) => c.name == 'link').type,
          ColumnType.url,
        );
      }
      String? kindOf(String _) => null;
      expect(
        Ontology.core.check('person', {
          'email': 'a@example.org',
          'link': 'https://example.org/a',
        }, kindOf),
        isEmpty,
      );
      expect(
        Ontology.core.check('person', {'email': '', 'link': ''}, kindOf),
        isEmpty,
      );
      expect(Ontology.core.check('person', {'link': 'see the card'}, kindOf), [
        '"link": "see the card" is not a URL (http or https)',
      ]);
    });

    test('uses the core article class fields and metadata', () {
      final columns = columnsForKind(Ontology.core, 'article', []);
      expect(columns.map((column) => column.name), [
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
      final byName = {for (final column in columns) column.name: column};
      expect(byName['status']!.type, ColumnType.select);
      expect(byName['status']!.options, [
        'unread',
        'skimmed',
        'read',
        'extracted',
        'cited',
      ]);
      expect(byName['status']!.readOnly, isFalse);
      expect(byName['url']!.type, ColumnType.url);
      expect(byName['url']!.readOnly, isTrue);
      expect(byName['finished']!.type, ColumnType.date);
    });
  });
}
