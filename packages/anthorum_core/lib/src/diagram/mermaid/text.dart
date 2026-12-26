// Text rules shared by the Mermaid parsers. No imports of them here:
// `parse.dart` imports them all, so it cannot hold these without a cycle.

const _entities = {
  'quot': '"',
  'lt': '<',
  'gt': '>',
  'amp': '&',
  'apos': "'",
  'nbsp': '\u00a0',
};

final _entity = RegExp(r'#(quot|lt|gt|amp|apos|nbsp|\d{1,7});');
final _break = RegExp(r'<br\s*/?>|\\n', caseSensitive: false);
final _spacedBreak = RegExp(r'\s*(?:<br\s*/?>|\\n)\s*', caseSensitive: false);

/// [text] with `<br>` and `\n` as [br] and `#quot;`-style codes, by name or
/// number, as their characters. With [tight] the spaces around a break go.
String mermaidDecode(String text, {String br = '\n', bool tight = false}) =>
    text.replaceAll(tight ? _spacedBreak : _break, br).replaceAllMapped(
      _entity,
      (m) {
        final code = m.group(1)!;
        final number = int.tryParse(code);
        if (number == null) return _entities[code]!;
        return number <= 0x10ffff ? String.fromCharCode(number) : m.group(0)!;
      },
    );

/// [text] without the spaces and then the quotes around it.
String mermaidUnquote(String text) {
  final t = text.trim();
  return t.length >= 2 && t.startsWith('"') && t.endsWith('"')
      ? t.substring(1, t.length - 1)
      : t;
}

final _cssClass = RegExp(r':::\w+(?:-\w+)*');
final _wordEnd = RegExp(r'\w$');

/// The arrows of a flowchart; groups 1 to 3 hold a label written inside one.
final mermaidFlowArrow = RegExp(
  r'--\s+(.+?)\s+-->|-\.\s+(.+?)\s+\.->|==\s+(.+?)\s+==>'
  r'|-\.->|-\.-|-->|---|==>|===',
);

/// [line] without its `:::cssClass` suffixes. Text in quotes, brackets or an
/// arrow (`-- text -->`)
/// stays as written, as does what follows the `:` of a member or a label.
/// In a [flowchart] that is instead the text between `|` and in `>flags]`.
String mermaidDropClasses(String line, {bool flowchart = false}) {
  if (!line.contains(':::')) return line;
  final out = StringBuffer();
  var depth = 0;
  var quoted = false;
  var piped = false;
  for (var i = 0; i < line.length; i++) {
    final char = line[i];
    if (char == '"') {
      quoted = !quoted;
    } else if (!quoted) {
      if ('[({'.contains(char)) {
        depth++;
      } else if ('])}'.contains(char)) {
        if (depth > 0) depth--;
      } else if (depth == 0 && !piped && '-='.contains(char)) {
        final arrow = mermaidFlowArrow.matchAsPrefix(line, i);
        if (arrow != null) {
          out.write(arrow[0]);
          i = arrow.end - 1;
          continue;
        }
      } else if (flowchart && depth == 0 && char == '|') {
        piped = !piped;
      } else if (flowchart &&
          depth == 0 &&
          char == '>' &&
          _wordEnd.hasMatch(line.substring(0, i))) {
        depth++;
      } else if (depth == 0 && !piped && char == ':') {
        final suffix = _cssClass.matchAsPrefix(line, i);
        if (suffix != null) {
          i = suffix.end - 1;
          continue;
        }
        // A lone `:` starts a label or a member: the rest is text.
        if (!flowchart) {
          out.write(line.substring(i));
          break;
        }
      }
    }
    out.write(char);
  }
  return out.toString();
}
