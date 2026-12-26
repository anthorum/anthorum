import 'dart:convert';

import '../board.dart';

const Map<String, Object?> kFamilyOntology = {
  'schema': 1,
  'id': 'family',
  'classes': {
    'person': {
      'is_a': 'thing',
      'fields': ['email', 'link', 'parents', 'adoptive_parents', 'spouse', 'partners', 'born', 'died', 'names', 'sex'],
    },
  },
  'slots': {
    'parents': {
      'type': 'entity',
      'range': 'person',
      'domain': ['person'],
    },
    'spouse': {
      'type': 'entity',
      'range': 'person',
      'max': 1,
      'domain': ['person'],
    },
    'adoptive_parents': {
      'type': 'entity',
      'range': 'person',
      'domain': ['person'],
    },
    // Every partnership, past and present: a link, optionally followed by
    // status and years ("[[id|Name]] divorced 2015").
    'partners': {
      'type': 'entity',
      'range': 'person',
      'domain': ['person'],
    },
    'born': {
      'type': 'date',
      'domain': ['person'],
    },
    'died': {
      'type': 'date',
      'domain': ['person'],
    },
    // Every name the person has had: "Nora Moss, married 1980".
    'names': {
      'domain': ['person'],
    },
    // Suggestions only: other values are read as unknown.
    'sex': {
      'max': 1,
      'options': ['male', 'female'],
      'domain': ['person'],
    },
  },
};

/// The second family pack (partners and adoptive parents, no names or sex).
const Map<String, Object?> kFamilyOntologyV2 = {
  'schema': 1,
  'id': 'family',
  'classes': {
    'person': {
      'is_a': 'thing',
      'fields': ['email', 'link', 'parents', 'adoptive_parents', 'spouse', 'partners', 'born', 'died'],
    },
  },
  'slots': {
    'parents': {'type': 'entity', 'range': 'person', 'domain': ['person']},
    'spouse': {'type': 'entity', 'range': 'person', 'max': 1, 'domain': ['person']},
    'adoptive_parents': {'type': 'entity', 'range': 'person', 'domain': ['person']},
    'partners': {'type': 'entity', 'range': 'person', 'domain': ['person']},
    'born': {'type': 'date', 'domain': ['person']},
    'died': {'type': 'date', 'domain': ['person']},
  },
};

/// The first family pack (one spouse, no partners): a vault that still has it
/// unchanged gets the current one.
const Map<String, Object?> kFamilyOntologyV1 = {
  'schema': 1,
  'id': 'family',
  'classes': {
    'person': {
      'is_a': 'thing',
      'fields': ['email', 'link', 'parents', 'spouse', 'born', 'died'],
    },
  },
  'slots': {
    'parents': {'type': 'entity', 'range': 'person', 'domain': ['person']},
    'spouse': {'type': 'entity', 'range': 'person', 'max': 1, 'domain': ['person']},
    'born': {'type': 'date', 'domain': ['person']},
    'died': {'type': 'date', 'domain': ['person']},
  },
};

bool _isPack(String text, Map<String, Object?> pack) {
  try {
    return const JsonEncoder().convert(jsonDecode(text)) == const JsonEncoder().convert(pack);
  } on FormatException {
    return false;
  }
}

/// Whether an installed family.json is the untouched first pack.
bool isFamilyPackV1(String text) => _isPack(text, kFamilyOntologyV1);

/// Whether an installed family.json is an untouched earlier pack.
bool isFamilyPackOld(String text) => isFamilyPackV1(text) || _isPack(text, kFamilyOntologyV2);

String familyPackJson() =>
    const JsonEncoder.withIndent('  ').convert(kFamilyOntology);

/// A family tree board as Family tree draws it: pinned to a person, only
/// person cards and connector points. A tree that Family tree saved (its
/// scope has `familyLinks`) stays one with another card on it: a pasted
/// picture once turned such a tree into a plain whiteboard.
bool isFamilyBoard(Board board) =>
    board.scopeEntity != null &&
    board.cards.any((c) => c.type == 'person') &&
    (board.scopeExtra.containsKey('familyLinks') ||
        board.cards.every((c) => c.type == 'person' || c.type == 'point'));
