// An email address in a text, and the link it becomes.

/// Pragmatic email matcher (not full RFC 5322): a local part, `@`, a dotted
/// domain with a 2+ letter TLD. Shared by parse-time and type-time detection.
final emailPattern = RegExp(
  r'[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}',
);

/// A character allowed in an email local part — used to find the true start of
/// an address so detection never begins mid-token.
bool isEmailLocalChar(int c) =>
    (c >= 48 && c <= 57) ||
    (c >= 65 && c <= 90) ||
    (c >= 97 && c <= 122) ||
    c == 46 || // .
    c == 95 || // _
    c == 37 || // %
    c == 43 || // +
    c == 45; // -

/// The Typst source for a bare email rendered as a clickable mailto link chip.
String mailtoLinkSource(String address) =>
    '#link("mailto:${address.replaceAll('%', '%25')}")[${address.replaceAll('@', r'\@')}]';
