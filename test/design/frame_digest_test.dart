import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'support/frame_digest.dart';

void main() {
  test('reads text nodes and their style and colour', () {
    final digest = frameDigest({
      'top': <Object?>[],
      'body': [
        {
          't': 'text',
          'v': 'Team A',
          'style': 'titleMedium',
          'color': 'onSurface',
        },
      ],
      'bottom': <Object?>[],
    });

    expect(digest.texts, [
      const FrameText('Team A', style: 'titleMedium', color: 'onSurface'),
    ]);
  });

  test('bare string children use bodyMedium', () {
    final digest = frameDigest({
      'body': [
        {
          't': 'col',
          'c': ['hello'],
        },
      ],
    });

    expect(digest.texts, [const FrameText('hello', style: 'bodyMedium')]);
  });

  test(
    'dialog text follows title, children, action, and cancel reading order',
    () {
      final digest = frameDigest({
        'body': [
          {
            't': 'dialog',
            'title': 'T',
            'action': 'Save',
            'c': ['Body'],
          },
        ],
      });

      expect(digest.texts.map((text) => text.text), [
        'T',
        'Body',
        'Save',
        'Cancel',
      ]);
    },
  );

  test('keeps overlay texts separate and names the side panel node', () {
    final digest = frameDigest({
      'body': [
        {'t': 'text', 'v': 'Body'},
      ],
      'overlay': [
        {
          'node': {'t': 'text', 'v': 'Panel text', 'name': 'Side panel'},
        },
      ],
    });

    expect(digest.texts.map((text) => text.text), ['Body']);
    expect(_overlayTexts(digest).map((text) => text.text), ['Panel text']);
    expect(digest.repeats['Side panel'], 1);
  });

  test('a counted chip contributes only its label as text', () {
    final digest = frameDigest({
      'body': [
        {'t': 'chip', 'v': 'All', 'count': 89},
      ],
    });

    expect(digest.texts, [const FrameText('All')]);
  });

  test('walks top, body, bottom, overlays, then children depth first', () {
    final digest = frameDigest({
      'top': [
        {'t': 'text', 'v': 'top'},
      ],
      'body': [
        {
          't': 'col',
          'c': [
            {'t': 'text', 'v': 'body 1'},
            {
              't': 'row',
              'c': [
                {'t': 'text', 'v': 'body 2'},
              ],
            },
          ],
        },
      ],
      'bottom': [
        {'t': 'text', 'v': 'bottom'},
      ],
      'overlay': [
        {
          'node': {
            't': 'col',
            'c': [
              {'t': 'text', 'v': 'overlay 1'},
              {'t': 'text', 'v': 'overlay 2'},
            ],
          },
        },
      ],
    });

    expect(digest.texts.map((text) => text.text), [
      'top',
      'body 1',
      'body 2',
      'bottom',
    ]);
    expect(digest.overlayTexts.map((text) => text.text), [
      'overlay 1',
      'overlay 2',
    ]);
  });

  test('collects text-bearing nodes in their specified field order', () {
    final nodes = <Object?>[
      {
        't': 'appbar',
        'v': 'App title',
        'sub': 'App sub',
        'leading': 'back',
        'actions': ['search'],
      },
      {'t': 'button', 'v': 'Button', 'icon': 'save'},
      {'t': 'chip', 'v': 'Chip', 'count': 3, 'icon': 'filter'},
      {'t': 'pill', 'v': 'Pill'},
      {'t': 'badge', 'v': 'Badge'},
      {
        't': 'input',
        'label': 'Input label',
        'hint': 'Input hint',
        'v': 'Input value',
        'icon': 'edit',
      },
      {
        't': 'tile',
        'lead': 'folder',
        'title': 'Tile title',
        'sub': 'Tile sub',
        'trail': 'Tile trail',
      },
      {'t': 'section', 'v': 'Section', 'action': 'See all'},
      {
        't': 'segmented',
        'items': ['One', 'Two'],
        'icons': ['first', 'second'],
      },
      {
        't': 'tabs',
        'items': ['Tab A', 'Tab B'],
      },
      {'t': 'snackbar', 'v': 'Snack', 'action': 'Undo'},
      {'t': 'dialog', 'title': 'Dialog', 'action': 'Save'},
      {'t': 'dialog', 'title': 'No cancel', 'cancel': '', 'action': 'Continue'},
      {'t': 'sheet', 'title': 'Sheet', 'sub': 'Sheet sub'},
      {
        't': 'emptystate',
        'title': 'Empty',
        'hint': 'Nothing here',
        'action': 'Create',
      },
      {'t': 'searchfield', 'hint': 'Search hint', 'v': 'Query'},
      {'t': 'fab', 'v': 'New'},
      {
        't': 'field',
        'label': 'Field',
        'v': ['alpha', 'beta'],
      },
      {'t': 'field', 'label': 'Empty field'},
      {'t': 'recordcard', 'title': 'Record title'},
      {
        't': 'gridtable',
        'cols': [
          {'title': 'Column A'},
          {'title': 'Column B'},
        ],
        'rows': [
          ['cell A1', 'cell B1'],
          [
            'cell A2',
            {'t': 'text', 'v': 'node cell'},
            null,
          ],
        ],
      },
    ];
    final digest = frameDigest({'body': nodes});

    expect(digest.texts.map((text) => text.text), [
      'App title',
      'App sub',
      'Button',
      'Chip',
      'Pill',
      'Badge',
      'Input label',
      'Input hint',
      'Input value',
      'Tile title',
      'Tile sub',
      'Tile trail',
      'Section',
      'See all',
      'One',
      'Two',
      'Tab A',
      'Tab B',
      'Snack',
      'Undo',
      'Dialog',
      'Save',
      'Cancel',
      'No cancel',
      'Continue',
      'Sheet',
      'Sheet sub',
      'Empty',
      'Nothing here',
      'Create',
      'Search hint',
      'Query',
      'New',
      'Field',
      'alpha',
      'beta',
      'Empty field',
      '+ add',
      'Record title',
      'Column A',
      'Column B',
      'cell A1',
      'cell B1',
      'cell A2',
      'node cell',
    ]);
    expect(
      digest.texts.firstWhere((text) => text.text == 'App title').style,
      'titleLarge',
    );
  });

  test('collects icons in document order from icon-bearing properties', () {
    final digest = frameDigest({
      'body': [
        {'t': 'icon', 'v': 'star'},
        {'t': 'iconbtn', 'v': 'close'},
        {'t': 'button', 'v': 'Save', 'icon': 'save'},
        {'t': 'chip', 'v': 'Filter', 'icon': 'filter'},
        {
          't': 'appbar',
          'v': 'Title',
          'leading': 'back',
          'actions': ['search', 'more_vert'],
        },
        {'t': 'tile', 'title': 'Item', 'lead': 'folder'},
        {
          't': 'segmented',
          'items': ['A', 'B'],
          'icons': ['one', 'two'],
        },
      ],
    });

    expect(digest.icons, [
      'star',
      'close',
      'save',
      'filter',
      'back',
      'search',
      'more_vert',
      'folder',
      'one',
      'two',
    ]);
  });

  test('tile trail icons are icons while trail labels remain text', () {
    final digest = frameDigest({
      'body': [
        {
          't': 'tile',
          'title': 'Closable',
          'trail': ['close'],
        },
        {
          't': 'tile',
          'title': 'Notes',
          'trail': ['12 notes'],
        },
      ],
    });

    expect(digest.texts.map((text) => text.text), isNot(contains('close')));
    expect(digest.icons, contains('close'));
    expect(digest.texts.map((text) => text.text), contains('12 notes'));
  });

  test('counts named nodes', () {
    final digest = frameDigest({
      'body': [
        {'t': 'col', 'name': 'Record'},
        {'t': 'row', 'name': 'Record'},
        {'t': 'card', 'name': 'Other'},
      ],
    });

    expect(digest.repeats, {'Record': 2, 'Other': 1});
  });

  test(
    'ignores raw, unknown, spacer, divider and box nodes but walks children',
    () {
      final digest = frameDigest({
        'body': [
          {
            't': 'raw',
            'v': 'hidden',
            'c': [
              {'t': 'text', 'v': 'raw child'},
            ],
          },
          {
            't': 'unknown',
            'v': 'hidden',
            'c': [
              {'t': 'text', 'v': 'unknown child'},
            ],
          },
          {
            't': 'spacer',
            'c': [
              {'t': 'text', 'v': 'spacer child'},
            ],
          },
          {
            't': 'divider',
            'c': [
              {'t': 'text', 'v': 'divider child'},
            ],
          },
          {
            't': 'box',
            'c': [
              {'t': 'text', 'v': 'box child'},
            ],
          },
        ],
      });

      expect(digest.texts.map((text) => text.text), [
        'raw child',
        'unknown child',
        'spacer child',
        'divider child',
        'box child',
      ]);
    },
  );

  test('summarizes the real Typst cards frame', () {
    final file = File('design/figcraft/specs/db_typst_cards_light.json');
    final spec = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    final digest = frameDigest(spec);
    final textValues = digest.texts.map((text) => text.text).toList();

    expect(textValues.first, 'Roster · 4');
    expect(
      textValues.indexOf('Team A'),
      lessThan(textValues.indexOf('Header')),
    );
    expect(digest.repeats['Record'], 4);
  });
}

List<FrameText> _overlayTexts(FrameDigest digest) {
  try {
    return ((digest as dynamic).overlayTexts as List).cast<FrameText>();
  } catch (error) {
    expect(
      error,
      isNull,
      reason: 'FrameDigest.overlayTexts should be available',
    );
    return const [];
  }
}
