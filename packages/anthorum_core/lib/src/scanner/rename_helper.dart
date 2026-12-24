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
      final import = helperImport.matchAsPrefix(source, i);
      if (import != null) {
        replace(i, import.end, '#import "/_system/$to.typ" as $to');
        i = import.end;
        continue;
      }
      final call = helperCall.matchAsPrefix(source, i);
      if (call != null) {
        replace(i, call.end, '${call[1]}$to');
        i = call.end;
      } else {
        i++;
      }
      i = _callName.matchAsPrefix(source, i)!.end;
      if (i < source.length && '({'.contains(source[i])) {
        open.add(40);
        i++;
      }
    } else {
      if (inCode && (unit == 97 || unit == 116)) {
        final call = helperCodeCall.matchAsPrefix(source, i);
        if (call != null) {
          replace(i, call.end, to);
          i = call.end;
          continue;
        }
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
  out.write(source.substring(copied));
  final text = out.toString();
  return (
    text: text,
    left: helperCall.allMatches(text).where((m) => m[2] != to).length,
  );
}

final _callName = RegExp(r'[\w.-]*');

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
  final used = {for (final m in helperCall.allMatches(text)) m[2]!};
  if (used.isEmpty) return text;
  final imported = {for (final m in helperImport.allMatches(text)) m[1]!};
  if (imported.containsAll(used)) return text;
  if (imported.isNotEmpty) {
    return renameHelperCalls(text, to: imported.first).text;
  }
  // Another way to import the helper (`: *`, another alias) is left alone.
  if (helperNames.any((name) => text.contains('/_system/$name.typ'))) {
    return text;
  }
  final name = used.length == 1 ? used.first : helperName;
  return '#import "/_system/$name.typ" as $name\n\n'
      '${used.length == 1 ? text : renameHelperCalls(text, to: name).text}';
}
