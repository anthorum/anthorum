import 'dart:convert';

const Map<String, Object?> kFamilyOntology = {
  'schema': 1,
  'id': 'family',
  'classes': {
    'person': {
      'is_a': 'thing',
      'fields': ['email', 'link', 'parents', 'adoptive_parents', 'spouse', 'partners', 'born', 'died'],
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

/// Whether an installed family.json is the untouched first pack.
bool isFamilyPackV1(String text) {
  try {
    return const JsonEncoder().convert(jsonDecode(text)) ==
        const JsonEncoder().convert(kFamilyOntologyV1);
  } on FormatException {
    return false;
  }
}

String familyPackJson() =>
    const JsonEncoder.withIndent('  ').convert(kFamilyOntology);
