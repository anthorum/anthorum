part of '../scanner.dart';

/// [source] with the helper imported and called as [to], and how many calls
/// still use the other name because they stand in code or a comment.
///
/// Only the import line and the helper's own functions change: ids, words,
/// tags and markers that contain the old name stay, and so does everything in
/// raw text and comments. Swapping [to] undoes it.
({String text, int left}) renameHelperCalls(
  String source, {
  String to = newHelperName,
}) {
  final out = StringBuffer();
  var copied = 0;
  void replace(int start, int end, String text) {
    out
      ..write(source.substring(copied, start))
      ..write(text);
    copied = end;
  }

  _visitLive(source, (i, inCode) {
    final unit = source.codeUnitAt(i);
    if (unit == 35) {
      final import = helperImport.matchAsPrefix(source, i);
      if (import != null) {
        replace(i, import.end, '#import "/_system/$to.typ" as $to');
        return import.end;
      }
      final call = helperCall.matchAsPrefix(source, i);
      if (call != null) {
        replace(i, call.end, '${call[1]}$to');
        return call.end;
      }
    } else if (inCode && (unit == 97 || unit == 116)) {
      final call = helperCodeCall.matchAsPrefix(source, i);
      if (call != null) {
        replace(i, call.end, to);
        return call.end;
      }
    }
    return null;
  });
  out.write(source.substring(copied));
  final text = out.toString();
  return (
    text: text,
    left: helperCall.allMatches(text).where((m) => m[2] != to).length,
  );
}

final _callName = RegExp(r'[\w.-]*');

/// Walks what Typst reads of [source]: raw text, comments, escaped characters
/// and the strings of code are left out. [visit] gets each place and whether
/// it is code, and may return where to go on.
void _visitLive(String source, int? Function(int at, bool inCode) visit) {
  // Open brackets around [i]: `(` for code, where a quote starts a string (and
  // a string can hold `//` or a backtick), `[` for content.
  final open = <int>[];
  var i = 0;
  while (i < source.length) {
    final unit = source.codeUnitAt(i);
    final inCode = open.isNotEmpty && open.last == 40;
    if (inCode && unit == 34) {
      i = _stringEnd(source, i);
    } else if (unit == 92 && !inCode) {
      i += 2;
    } else if (unit == 47 &&
        source.startsWith('//', i) &&
        !_isUrlSlash(source, i)) {
      i = source.indexOf('\n', i);
      if (i < 0) break;
    } else if (unit == 47 && source.startsWith('/*', i)) {
      i = _skipBlockComment(source, i);
    } else if (unit == 96) {
      i = _skipRaw(source, i);
    } else if (unit == 35) {
      i = visit(i, inCode) ?? i + 1;
      i = _callName.matchAsPrefix(source, i)!.end;
      if (i < source.length && '({'.contains(source[i])) {
        open.add(40);
        i++;
      }
    } else {
      if (visit(i, inCode) case final next?) {
        i = next;
        continue;
      }
      if (inCode && (unit == 40 || unit == 123)) {
        open.add(40);
      } else if (open.isNotEmpty && unit == 91) {
        open.add(91);
      } else if (inCode ? unit == 41 || unit == 125 : unit == 93) {
        if (open.isNotEmpty) open.removeLast();
      }
      i++;
    }
  }
}

/// Another way to import the helper (`: *`, another alias).
final _otherHelperImport = RegExp(
  '#?import\\s+"[^"\\n]*/_system/(?:${helperNames.join('|')})\\.typ"',
);

int _stringEnd(String source, int quote) {
  var i = quote + 1;
  while (i < source.length && source.codeUnitAt(i) != 34) {
    i += source.codeUnitAt(i) == 92 ? 2 : 1;
  }
  return i + 1;
}

/// [text] with every helper call it makes backed by an import.
///
/// Text pasted from another page, or written while a device did not know yet
/// that the vault was converted, can use the other name: those calls take the
/// name the page imports. A page with no import gets one.
String withHelperImport(String text) {
  if (!helperCall.hasMatch(text)) return text;
  // Only what Typst runs counts: an import in a comment gives nothing.
  final used = <String>{}, imported = <String>{};
  var other = false;
  _visitLive(text, (i, inCode) {
    final unit = text.codeUnitAt(i);
    if (unit == 35) {
      if (helperCall.matchAsPrefix(text, i) case final call?) {
        used.add(call[2]!);
      } else if (helperImport.matchAsPrefix(text, i) case final import?) {
        imported.add(import[1]!);
      }
    }
    if (unit == 35 || inCode && unit == 105) {
      other = other || _otherHelperImport.matchAsPrefix(text, i) != null;
    }
    return null;
  });
  if (imported.containsAll(used)) return text;
  if (imported.isNotEmpty) {
    return renameHelperCalls(text, to: imported.first).text;
  }
  if (other) return text; // left alone
  final name = used.length == 1 ? used.first : helperName;
  return '#import "/_system/$name.typ" as $name\n\n'
      '${used.length == 1 ? text : renameHelperCalls(text, to: name).text}';
}
