import 'dart:io';

/// Page names that went wrong once, or could: use the whole list for anything
/// that packs, sends, copies or renames files, and compare names and contents
/// at the end, not only the count.
final difficultNames = [
  // Over 100 bytes, the limit of a plain tar header, in 1 and 2 bytes a letter.
  'A long name that goes on and on until it has more than one hundred bytes '
      'and then a few more to be sure',
  'Длинное имя страницы, в котором больше ста байтов, хотя букв совсем не '
      'так много',
  // One name in two spellings: й as one sign, and as и with a breve.
  'Мой дневник',
  'Чужои\u0306 дневник',
  'Cafe\u0301 list',
  // Only the capitals differ: one file on most disks of a Mac or a PC.
  'Reading list',
  if (Platform.isLinux) 'reading List',
  // Signs with a meaning in Typst, in an address or in a shell.
  "It's 'quoted'",
  '50% off #1 & more',
  r'$HOME [x] {y} @z ~ + = ;',
  'a..b',
  'dot.typ',
  ' leading space',
  '日本語のページ',
  'emoji 👩‍👩‍👧 family',
];
