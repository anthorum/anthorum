/// The spellings a search tries: the query and its Cyrillic or Latin form.
library;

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
