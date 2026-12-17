import 'values.dart';

final _inline = RegExp(
  r'`+[^`\n]+`+|\[([^\]\n]+)\]\(([^)\n]+)\)|https?://[^\s<>]+|\*\*([^*\n]+)\*\*|\*(?!\s)([^*\n]*?\S)\*|(?<![\p{L}\p{N}])_([^_\n]+)_(?![\p{L}\p{N}])',
  unicode: true,
);

String _escapeText(String text) =>
    escapeMarkup(text).replaceAll('>', r'\>').replaceAll('~', r'\~');

String _convertInline(String text) {
  final result = StringBuffer();
  var end = 0;
  for (final match in _inline.allMatches(text)) {
    result.write(_escapeText(text.substring(end, match.start)));
    final token = match[0]!;
    if (token.startsWith('`')) {
      result.write(token);
    } else if (match[1] != null) {
      result.write(
        '#link(${typstString(match[2]!)})[${_convertInline(match[1]!)}]',
      );
    } else if (token.startsWith('http')) {
      final url = token.replaceFirst(RegExp(r'[.,;:!?)]+$'), '');
      result.write('#link(${typstString(url)})');
      result.write(_escapeText(token.substring(url.length)));
    } else if (match[3] != null) {
      result.write('*${_convertInline(match[3]!)}*');
    } else {
      result.write('_${_convertInline(match[4] ?? match[5]!)}_');
    }
    end = match.end;
  }
  result.write(_escapeText(text.substring(end)));
  return result.toString();
}

String markdownToTypst(String markdown, {int headingOffset = 0}) {
  var inFence = false;
  String? fence;
  final converted = markdown
      .split('\n')
      .map((line) {
        final marker = RegExp(r'^\s*(`{3,}|~{3,})').firstMatch(line);
        if (inFence) {
          if (marker != null &&
              marker[1]![0] == fence![0] &&
              marker[1]!.length >= fence!.length) {
            inFence = false;
          }
          return line;
        }
        if (marker != null) {
          inFence = true;
          fence = marker[1];
          return line;
        }
        final heading = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(line);
        if (heading != null) {
          final level = heading[1]!.length + headingOffset;
          return '${'=' * (level < 1 ? 1 : level)} ${_convertInline(heading[2]!)}';
        }
        final list = RegExp(r'^(\s*)([-+*]|\d+\.)\s+(.*)$').firstMatch(line);
        if (list != null) {
          final bullet = RegExp(r'^\d').hasMatch(list[2]!) ? '+' : list[2]!;
          return '${list[1]}$bullet ${_convertInline(list[3]!)}';
        }
        final converted = _convertInline(line);
        return converted.startsWith('=') ? '\\$converted' : converted;
      })
      .join('\n');
  return inFence
      ? '$converted${converted.endsWith('\n') ? '' : '\n'}$fence'
      : converted;
}
