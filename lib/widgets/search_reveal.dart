import 'package:flutter/widgets.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;

TextRange? findSearchRevealRange(
  String text,
  String query, {
  int? preferredOffset,
}) {
  final needle = unorm.nfc(query).toLowerCase();
  if (needle.isEmpty) return null;
  final normalized = unorm.nfc(text).toLowerCase();
  var normalizedStart = normalized.indexOf(needle);
  if (preferredOffset != null &&
      preferredOffset >= 0 &&
      preferredOffset < text.length) {
    final candidate = unorm.nfc(text.substring(preferredOffset)).toLowerCase();
    if (candidate.startsWith(needle)) {
      normalizedStart = _normalizedOffset(text, preferredOffset);
    }
  }
  if (normalizedStart < 0) return null;
  final start = _originalOffset(text, normalizedStart);
  final end = _originalOffset(text, normalizedStart + needle.length);
  return TextRange(start: start, end: end);
}

int _normalizedOffset(String text, int originalOffset) =>
    unorm.nfc(text.substring(0, originalOffset)).length;

/// Where the start of [text] ends that holds [normalizedOffset] characters once
/// normalized. Walks letter by letter (with its accents), because a letter
/// normalizes the same alone as in the text.
int _originalOffset(String text, int normalizedOffset) {
  if (normalizedOffset <= 0) return 0;
  var original = 0, normalized = 0;
  for (final letter in text.characters) {
    final length = unorm.nfc(letter).length;
    if (normalized + length < normalizedOffset) {
      normalized += length;
      original += letter.length;
      continue;
    }
    if (normalized + length == normalizedOffset) {
      return original + letter.length;
    }
    for (var part = 1; part < letter.length; part++) {
      if (normalized + unorm.nfc(letter.substring(0, part)).length >=
          normalizedOffset) {
        return original + part;
      }
    }
    return original + letter.length;
  }
  return original;
}
