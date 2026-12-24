/// The two names a note may call the Typst helper by.
///
/// Notes written before the rename say `#tylog.task(…)`, converted ones say
/// `#anthorum.task(…)`. Both are read everywhere; [helperName] is the one new
/// text is written with.
library;

import 'dart:convert';

import 'storage.dart';

const oldHelperName = 'tylog';
const newHelperName = 'anthorum';
const helperNames = [oldHelperName, newHelperName];

/// The setting that says a vault uses the new name: made with it or converted.
/// It syncs, so every device writes the same name.
const helperNamePath = '_system/settings/helper.json';

/// What [helperNamePath] holds for a vault that uses [name].
String helperNameSetting(String name) => '${jsonEncode({'name': name})}\n';

/// The name new text calls the helper by, set when a vault opens. Per
/// isolate: a `compute()` body that writes calls sets it from its request.
String helperName = oldHelperName;

/// Reads [helperNamePath] into [helperName]. A missing or unreadable file means
/// the vault was not converted.
Future<void> loadHelperName(VaultStorage storage) async {
  var name = oldHelperName;
  try {
    if (await storage.exists(helperNamePath)) {
      final json = jsonDecode(await storage.readText(helperNamePath));
      if (json is Map && json['name'] == newHelperName) name = newHelperName;
    }
  } catch (_) {
    // Written by hand or half synced: keep the name every version reads.
  }
  helperName = name;
}

/// The name to use for a call put into [text]: what the page imports, or
/// [helperName] when it imports neither.
String helperNameIn(String text) =>
    helperImport.firstMatch(text)?.group(1) ?? helperName;

String helperPathFor(String name) => '_system/$name.typ';

const _functions =
    'note|ref-note|tag|task|date-ref|attachment|passage|document';

/// A helper call or `#show` rule: group 1 is what stands before the name,
/// group 2 the name.
final helperCall = RegExp(
  '(#(?:show\\s*:\\s*)?)(tylog|anthorum)(?=\\.(?:$_functions)(?![\\w-]))',
);

/// A call inside other code, which has no `#`: `(tylog.ref-note("a")[A],)`.
final helperCodeCall = RegExp(
  '(?<![\\w#./\\\\-])(tylog|anthorum)(?=\\.(?:$_functions)\\()',
);

/// `#import "/_system/<name>.typ" as <name>`, group 1 the name.
final helperImport = RegExp(
  r'#import "/_system/(tylog|anthorum)\.typ" as \1(?![\w-])',
);

/// Where `#<helper>.<function>(` first stands in [source], or -1.
int indexOfHelperCall(String source, String function, [int from = 0]) {
  var best = -1;
  for (final name in helperNames) {
    final at = source.indexOf('#$name.$function(', from);
    if (at >= 0 && (best < 0 || at < best)) best = at;
  }
  return best;
}

bool hasHelperCall(String source, String function) =>
    indexOfHelperCall(source, function) >= 0;

/// Whether [source] has the call `#<helper>.<function>(` at [at].
bool startsWithHelperCall(String source, String function, [int at = 0]) =>
    helperNames.any((name) => source.startsWith('#$name.$function(', at));

/// Whether [source] carries the header every Anthorum-written note has.
bool hasNoteHeader(String source) =>
    helperNames.any((name) => source.contains('#show: $name.note'));

/// [text] with the helper under its old name, for comparing and hashing: a
/// converted note is the same note, so records kept by a content hash (found
/// mentions, search chunks) stay valid. `old_names` in `tool/helper_name.py`
/// must do the same.
String withOldHelperName(String text) => text
    .replaceAllMapped(
      helperImport,
      (_) => '#import "/_system/$oldHelperName.typ" as $oldHelperName',
    )
    .replaceAllMapped(helperCall, (m) => '${m[1]}$oldHelperName')
    .replaceAll(helperCodeCall, oldHelperName);
