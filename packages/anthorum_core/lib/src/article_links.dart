/// Bare web links in a note, and turning one into a link to the article the
/// article pipeline made from it.
library;

import 'helper_name.dart';
import 'models.dart';
import 'values.dart';

/// A bare URL as written in the source (`\_` escapes and all) and as the
/// web knows it (the job's `url`).
class BareLink {
  const BareLink(this.start, this.end, this.source, this.url);
  final int start;
  final int end;
  final String source;
  final String url;
}

/// Brackets belong to an address only in pairs, as in Typst.
final _url = RegExp(
  r'https?://(?:[^\s<>()\[\]"`]'
  r'|\((?:[^\s<>()\[\]"`]|\([^\s<>()\[\]"`]*\))*\)'
  r'|\[[^\s<>()\[\]"`]*\])+',
);
final _call = RegExp(r'#[A-Za-z_][\w-]*(?:\.[A-Za-z_][\w-]*)*\(');
final _statement = RegExp(
  r'#(?:let|set|show|import|include|if|for|while|context|return)\b',
);

/// What goes on after a call: `#a("x").replace("y", "z")`.
final _chained = RegExp(r'(?:\.[A-Za-z_][\w-]*)*\(');

/// The addresses in the text of [source]. Raw text, comments, strings and the
/// code around them are passed over, whatever line they are on.
Iterable<Match> _urlsInText(String source) sync* {
  const text = 0, code = 1, statement = 2;
  // What each open bracket holds; the note itself is text.
  final open = [text];
  var i = 0;
  while (i < source.length) {
    if (open.last == text) {
      if (_url.matchAsPrefix(source, i) case final url?) {
        yield url;
        i = url.end;
        continue;
      }
    }
    if (source.startsWith('//', i)) {
      final end = source.indexOf('\n', i);
      if (end < 0) return;
      i = end;
      continue;
    }
    if (source.startsWith('/*', i)) {
      var depth = 1;
      i += 2;
      while (i < source.length && depth > 0) {
        final two = source.startsWith('/*', i)
            ? 1
            : source.startsWith('*/', i)
            ? -1
            : 0;
        depth += two;
        i += two == 0 ? 1 : 2;
      }
      continue;
    }
    final sign = source[i];
    if (sign == '`') {
      var ticks = i;
      while (ticks < source.length && source[ticks] == '`') {
        ticks++;
      }
      if (ticks - i == 2) {
        i = ticks; // Empty raw text.
        continue;
      }
      final end = source.indexOf('`' * (ticks - i), ticks);
      if (end < 0) return;
      i = end + ticks - i;
      continue;
    }
    if (open.last == text) {
      if (sign == r'\') {
        i += 2;
        continue;
      }
      if (sign == '#' &&
          i + 1 < source.length &&
          '({'.contains(source[i + 1])) {
        open.add(code);
        i += 2;
        continue;
      }
      if (sign == '#') {
        final start = _statement.matchAsPrefix(source, i);
        final call = start ?? _call.matchAsPrefix(source, i);
        if (call != null) {
          open.add(start == null ? code : statement);
          i = call.end;
          continue;
        }
      }
      if (sign == '[') open.add(text);
      if (sign == ']' && open.length > 1) open.removeLast();
      i++;
      continue;
    }
    if (sign == '"') {
      i++;
      while (i < source.length && source[i] != '"') {
        i += source[i] == r'\' ? 2 : 1;
      }
    } else if (sign == '(' || sign == '{') {
      open.add(code);
    } else if (sign == '[') {
      open.add(text);
    } else if (sign == ')' || sign == '}') {
      if (open.last == code) {
        open.removeLast();
        final more = open.last == text
            ? _chained.matchAsPrefix(source, i + 1)
            : null;
        if (more != null) {
          open.add(code);
          i = more.end;
          continue;
        }
      }
    } else if (open.last == statement && (sign == '\n' || sign == ']')) {
      // A bracket that closes the text around the statement is that text's.
      open.removeLast();
      if (sign == ']') continue;
    }
    i++;
  }
}

/// URLs typed as plain text: not inside a call (`#link("…")`, a ref-note
/// label), a comment or raw text.
List<BareLink> bareLinks(String source) {
  final links = <BareLink>[];
  for (final match in _urlsInText(source)) {
    final lineStart = source.lastIndexOf('\n', match.start) + 1;
    final before = source.substring(lineStart, match.start);
    // Inside `#call(` or its `[label]` on the same line: not ours to touch.
    final call = before.lastIndexOf('#');
    if (call >= 0 &&
        RegExp(r'^#[\w.-]+[(\[]').hasMatch(before.substring(call)) &&
        !before.substring(call).contains(']')) {
      continue;
    }
    var raw = match.group(0)!;
    // Sentence punctuation after a link is not part of it.
    raw = raw.replaceFirst(RegExp(r'[.,;:!?\\]+$'), '');
    links.add(
      BareLink(match.start, match.start + raw.length, raw, unescapeMarkup(raw)),
    );
  }
  return links;
}

/// Replaces every bare spelling of [url] with a link to [article], titled.
/// The URL itself lives on in the article note. Returns [source] unchanged
/// when the link is gone or already replaced.
String linkArticle(String source, String url, NoteRef article) {
  final hits = bareLinks(source).where((link) => link.url == url).toList();
  if (hits.isEmpty) return source;
  var title = article.title;
  if (title.trim().isEmpty) {
    final host = Uri.tryParse(url)?.host.replaceFirst(RegExp(r'^www\.'), '');
    title = host == null || host.isEmpty ? url : host;
  }
  final replacement =
      '#$helperName.ref-note(${typstString(article.id)})'
      '[${escapeMarkup(title)}]';
  var out = source;
  for (final link in hits.reversed) {
    out = out.replaceRange(link.start, link.end, replacement);
  }
  return out;
}
