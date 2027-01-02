// Feature: mcp

// What the online door (`anthorum mcp <vault> --http`) may see of a vault.
// A note with the tag `private`, or in a folder of `online_closed`, does not
// exist for it. All tools read through [OnlineDoor.storage], so the rule is
// here and not in each tool; the last answer is looked through once more.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/values.dart' show escapeMarkup;
import 'package:crypto/crypto.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;

/// What stands in an answer where a closed note was named.
const closedMark = '[closed]';

/// One line for each call over the online door.
const onlineCallsPath = '_system/online/calls.jsonl';

typedef NoteNames = ({String path, String id, List<String> titles});

/// The names of the closed notes, and how to take them out of a text.
class ClosedNames {
  ClosedNames(Iterable<NoteNames> notes) {
    for (final (:path, :id, :titles) in notes) {
      final slash = path.lastIndexOf('/');
      final dir = path.substring(0, slash), file = path.substring(slash + 1);
      final stem = file.substring(0, file.length - '.typ'.length);
      for (final form in _forms(path)) {
        _paths
          ..add(form.toLowerCase())
          ..add(form.substring(0, form.length - 4).toLowerCase());
      }
      _add(file, dir: dir);
      _add(stem, dir: dir, needsDir: true);
      for (final form in _forms(id)) {
        _ids.add(form.toLowerCase());
      }
      _add(id);
      for (final title in titles) {
        for (final form in _forms(title)) {
          _titles.add(form.toLowerCase());
        }
        _add(title);
      }
    }
    for (final needles in _byWord.values) {
      needles.sort((a, b) => b.text.length.compareTo(a.text.length));
    }
  }

  final _paths = <String>{}, _ids = <String>{}, _titles = <String>{};
  final _byWord = <String, List<_Needle>>{};
  final _signs = <String>{};

  /// The same names give the same text here.
  String get stamp => jsonEncode([
    (_paths.toList()..sort()),
    (_ids.toList()..sort()),
    (_titles.toList()..sort()),
  ]);

  static final _word = RegExp(r'[\p{L}\p{N}]+', unicode: true);
  static final _inWord = RegExp(r'[\p{L}\p{N}\p{M}]', unicode: true);
  static final _day = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  /// Words of the file format. A note with such a name must not break the
  /// header of every other note.
  static const _format = {
    'anthorum', 'article', 'chat', 'daily', 'done', 'event', 'false', //
    'high', 'low', 'new', 'normal', 'note', 'organization', 'person', 'place',
    'private', 'project', 'record', 'screenshot', 'task', 'todo', 'true',
    'tylog', 'urgent', 'doing', 'cancelled', factKind,
  };

  /// A Mac may spell an accent as two characters.
  static Set<String> _forms(String text) => {
    for (final t in {text.trim(), escapeMarkup(text.trim())}) ...{
      t,
      unorm.nfc(t),
      unorm.nfd(t),
      // As it stands inside quotes.
      t.replaceAll(r'\', r'\\').replaceAll('"', r'\"'),
    },
  };

  void _add(String name, {String? dir, bool needsDir = false}) {
    for (final form in _forms(name)) {
      if (form.isEmpty) continue;
      // A day is the name of a journal page and also just a day: only links
      // and paths to the page are taken out.
      if (dir == null && _day.hasMatch(form)) continue;
      // One plain word is a name only where it stands as one: "Health" in
      // quotes or brackets, not in a sentence.
      final exact =
          dir == null &&
          (form.length < 4 ||
              !form.contains(RegExp(r'[^\p{L}]', unicode: true)) ||
              !form.contains(RegExp(r'[^\d]')));
      if (exact && _format.contains(form.toLowerCase())) continue;
      final text = exact ? form : _lower(form);
      final first = _word.firstMatch(_lower(form));
      if (first == null) {
        _signs.add(form);
        continue;
      }
      (_byWord[first[0]!] ??= []).add(
        _Needle(
          text,
          first.start,
          exact: exact,
          dir: dir == null ? null : _lower(dir),
          needsDir: needsDir,
        ),
      );
    }
  }

  /// Small letters, with every character where it was.
  static String _lower(String text) {
    final lower = text.toLowerCase();
    if (lower.length == text.length) return lower;
    return String.fromCharCodes([
      for (final unit in text.codeUnits)
        switch (String.fromCharCode(unit).toLowerCase().codeUnits) {
          [final one] => one,
          _ => unit,
        },
    ]);
  }

  bool get isEmpty => _ids.isEmpty;

  bool _named(String target) {
    var name = target.trim().toLowerCase();
    if (name.startsWith('note:')) name = name.substring(5).trim();
    name = name.split('#').first;
    if (name.startsWith('/')) name = name.substring(1);
    return _ids.contains(name) || _paths.contains(name);
  }

  static final _refNote = RegExp(
    r'#?(?:\w+\.)?ref-note\(\s*\\?"([^"\\]*)\\?"[^)]*\)',
  );
  static final _wikiLink = RegExp(r'\[\[([^\[\]|#\n]+)[^\[\]\n]*\]\]');

  String _withoutLinks(String text) {
    final out = StringBuffer();
    var done = 0;
    for (final link in _refNote.allMatches(text)) {
      if (link.start < done || !_named(link[1]!)) continue;
      // The words of the link, which are often the title.
      var end = link.end;
      if (end < text.length && text[end] == '[') {
        var depth = 0;
        for (var i = end; i < text.length; i++) {
          final char = text[i];
          if (char == r'\') {
            i++;
          } else if (char == '[') {
            depth++;
          } else if (char == ']' && --depth == 0) {
            end = i + 1;
            break;
          }
        }
      }
      out
        ..write(text.substring(done, link.start))
        ..write(closedMark);
      done = end;
    }
    out.write(text.substring(done));
    return out.toString().replaceAllMapped(
      _wikiLink,
      (link) =>
          _named(link[1]!) || _titles.contains(link[1]!.trim().toLowerCase())
          ? closedMark
          : link[0]!,
    );
  }

  /// [text] without the ids, titles and paths of the closed notes.
  String clean(String text) {
    if (isEmpty || text.isEmpty) return text;
    var source = _withoutLinks(text);
    for (final sign in _signs) {
      source = source.replaceAll(sign, closedMark);
    }
    final lower = _lower(source);
    final out = StringBuffer();
    var done = 0;
    for (final word in _word.allMatches(lower)) {
      if (word.start < done) continue;
      for (final needle in _byWord[word[0]] ?? const <_Needle>[]) {
        final at = word.start - needle.lead;
        if (at < done ||
            !(needle.exact ? source : lower).startsWith(needle.text, at)) {
          continue;
        }
        final end = at + needle.text.length;
        final start = _startOf(lower, at, end, needle);
        if (start == null) continue;
        out
          ..write(source.substring(done, start < done ? done : start))
          ..write(closedMark);
        done = end;
        break;
      }
    }
    out.write(source.substring(done));
    return out.toString();
  }

  /// Where the name at [at] begins, with the folder before it; null when
  /// these letters are part of another name.
  int? _startOf(String text, int at, int end, _Needle needle) {
    String char(int i) => i < 0 || i >= text.length ? '' : text[i];
    bool inWord(int i) => _inWord.hasMatch(char(i));
    if (inWord(at - 1) || inWord(end)) return null;
    if (needle.exact) {
      if (!const {'"', '[', ':'}.contains(char(at - 1)) ||
          !const {'"', ']', r'\', '#'}.contains(char(end))) {
        return null;
      }
      // "title": is a key.
      return text.startsWith(RegExp(r'\\?"\s*:'), end) ? null : at;
    }
    if (!needle.text.contains(' ')) {
      if (const {'-', '_'}.contains(char(at - 1)) && inWord(at - 2)) {
        return null;
      }
      if (const {'-', '_', '.'}.contains(char(end)) &&
          inWord(end + 1) &&
          !text.startsWith('.typ', end)) {
        return null;
      }
    }
    final dir = needle.dir;
    if (dir == null) return at;
    final full = at - dir.length - 1;
    if (full >= 0 && text.startsWith('$dir/', full)) return full;
    if (char(at - 1) != '/') return needle.needsDir ? null : at;
    // A part of the path: ../folder/page.typ
    var from = at;
    while (from > 0 && !' \t\n"\'()[],<>'.contains(text[from - 1])) {
      from--;
    }
    final part = text
        .substring(from, at)
        .replaceFirst(RegExp(r'^(?:\.{0,2}/)+'), '');
    return part.isEmpty || '/$dir/'.endsWith('/$part') ? from : null;
  }

  /// Keys whose value is the id of a note, also when that is a day.
  static const _idKeys = {
    'id', 'note', 'src', 's', 'o', 'item', 'target', 'entity', 'subject', //
  };

  /// [json] without the parts that name a closed note: the whole item of a
  /// list, or the whole object. `named`: what holds [json] has to go too.
  ({Object? value, bool named}) prune(Object? json, [String key = '']) {
    switch (json) {
      case final String text:
        return (
          value: text,
          named: clean(text) != text || _idKeys.contains(key) && _named(text),
        );
      case final List<Object?> list:
        final kept = <Object?>[];
        for (final item in list) {
          final (:value, :named) = prune(item, key);
          if (!named) kept.add(value);
        }
        return (value: kept, named: false);
      case final Map<Object?, Object?> map:
        // An object of objects is a collection: only the one entry goes.
        final collection = map.values.every((v) => v is Map);
        final kept = <String, Object?>{};
        var any = false;
        for (final MapEntry(:key, value: inner) in map.entries) {
          final (:value, :named) = prune(inner, '$key');
          if (named || clean('$key') != '$key') {
            any = true;
          } else {
            kept['$key'] = value;
          }
        }
        return (value: kept, named: any && !collection);
      default:
        return (value: json, named: false);
    }
  }
}

class _Needle {
  const _Needle(
    this.text,
    this.lead, {
    required this.exact,
    required this.dir,
    required this.needsDir,
  });

  final String text;

  /// How many characters stand before its first word.
  final int lead;

  /// Only between quotes or brackets, and in the same letters.
  final bool exact;

  /// The folder of the file with this name.
  final String? dir;

  /// Not a name without its folder.
  final bool needsDir;
}

typedef _Seen = ({
  int? size,
  DateTime? modified,
  bool private,
  NoteNames? names,
  Set<String> cites,
});

/// The one way of the HTTP server into the vault at [root]. Calls run one
/// after the other: they share what was read.
class OnlineDoor {
  OnlineDoor(this.root, {required this.tools}) : _raw = LocalVaultStorage(root);

  final Directory root;

  /// The names of the tools there are, for the log.
  final Set<String> tools;
  final LocalVaultStorage _raw;

  /// The vault as this door sees it. Reads only.
  late final VaultStorage storage = _OnlineStorage(this, _raw);

  late NoteLookup notes = NoteLookup(root, view: storage);
  ExploreCache explore = ExploreCache();

  final _seen = <String, _Seen>{};
  final _open = <String>{};
  ClosedNames _closed = ClosedNames(const []);
  Set<String> _allIds = const {};
  List<String> _folders = const [];
  Map<String, String> _synonyms = const {};
  String? _rules;
  Set<String> _privateInIndex = const {};
  String? _indexStamp;

  VaultIndex? _index;
  Uint8List? _indexBytes;
  DateTime _indexMade = DateTime.now();
  bool _indexFresh = false;
  Future<void> _turn = Future.value();

  /// Whether the note at [path] is there for this door.
  bool sees(String path) => _open.contains(path);

  /// Whether [text], as it is on the disk, names a closed note: the chat saw
  /// [closedMark] there.
  bool namesClosed(String text) => _closed.clean(text) != text;

  /// Every open note with its text, as this door shows it.
  Stream<({String path, String source})> pages() async* {
    for (final path in _open.toList()..sort()) {
      try {
        yield (path: path, source: await storage.readText(path));
      } on FileSystemException {
        // Gone or closed since this call began.
      }
    }
  }

  static String _plain(String path) => unorm.nfc(path).toLowerCase();

  bool _inClosedFolder(String path) {
    final plain = _plain(path);
    return _folders.any(
      (f) => f.isEmpty || plain == f || plain.startsWith('$f/'),
    );
  }

  /// The closed folders. A rule that can't be read closes the door: it must
  /// not open a folder by accident.
  Future<List<String>> _readFolders() async {
    final json = await readSettingsMap(_raw, agentWritesPath, now: true);
    final given = json?['online_closed'];
    if (given == null) return const [];
    if (given is! List || given.any((f) => f is! String)) {
      throw const FormatException('online_closed is not a list of folders');
    }
    return [
      for (final folder in given.cast<String>())
        _plain(
          folder
              .trim()
              .replaceAll(r'\', '/')
              .split('/')
              .where((part) => part.isNotEmpty && part != '.')
              .join('/'),
        ),
    ];
  }

  bool _isPrivate(NoteRef note) =>
      note.tags.any((tag) => tag == 'private' || _synonyms[tag] == 'private');

  /// Whether the text read now has the tag, whatever was seen before.
  bool _turnedPrivate(String path, String text) =>
      (_synonyms.isNotEmpty || text.toLowerCase().contains('private')) &&
      _isPrivate(scanNote(path, text));

  static final _cite = RegExp(r'note:\s*([^\s"\\]+)');

  /// Looks again which notes are closed. Only what changed is read.
  Future<void> _look() async {
    _indexFresh = false;
    final folders = await _readFolders();
    final synonyms = await loadTagSynonyms(_raw);
    final rules = jsonEncode([folders, synonyms]);
    if (rules != _rules) {
      _seen.clear();
      _rules = rules;
      _folders = folders;
      _synonyms = synonyms;
    }
    // A tag that a page takes from a file it imports is only in the index.
    final saved = await _raw.stat(AnthorumVaultPaths.index);
    final stamp = saved == null ? '' : noteFingerprint(saved);
    if (stamp != _indexStamp) {
      _privateInIndex = {
        for (final note
            in (await loadVaultIndex(_raw))?.notes ?? const <NoteRef>[])
          if (_isPrivate(note)) note.path,
      };
      _indexStamp = stamp;
    }
    final here = <String>{};
    for (final folder in noteFolders) {
      for (final entry in await _raw.list(path: folder, recursive: true)) {
        final path = entry.path;
        if (entry.isDirectory || !path.endsWith('.typ') || entry.size == null) {
          continue;
        }
        here.add(path);
        final known = _seen[path];
        if (known != null &&
            known.size == entry.size &&
            known.modified == entry.modified) {
          continue;
        }
        _seen[path] = await _readNames(entry);
      }
    }
    _seen.removeWhere((path, _) => !here.contains(path));

    final closed = <String>{
      for (final MapEntry(key: path, value: seen) in _seen.entries)
        if (seen.private ||
            _privateInIndex.contains(path) ||
            _inClosedFolder(path))
          path,
    };
    // A decision that rests on a closed note tells what the note says.
    for (var before = -1; before != closed.length;) {
      before = closed.length;
      final ids = {for (final path in closed) ?_seen[path]!.names?.id};
      for (final MapEntry(key: path, value: seen) in _seen.entries) {
        if (seen.cites.any(ids.contains)) closed.add(path);
      }
    }
    _open
      ..clear()
      ..addAll(here.difference(closed));
    _allIds = {for (final seen in _seen.values) ?seen.names?.id};
    final names = ClosedNames([
      for (final path in closed)
        _seen[path]!.names ?? (path: path, id: path, titles: const []),
    ]);
    if (names.stamp != _closed.stamp) {
      // What was kept holds the names as they were cleaned before.
      _closed = names;
      notes = NoteLookup(root, view: storage);
      explore = ExploreCache();
      _index = null;
      _indexBytes = null;
    }
  }

  Future<_Seen> _readNames(VaultStorageEntry entry) async {
    final path = entry.path;
    try {
      final text = await _raw.readText(path);
      final note = scanNote(path, text);
      return (
        size: entry.size,
        modified: entry.modified,
        private: _isPrivate(note),
        names: (
          path: path,
          id: note.id,
          titles: [
            note.title,
            ...note.aliases,
            // A task has an id of its own, which other pages can name.
            for (final call in locateTypstCalls(
              text,
              names: const {'tylog.task'},
            ))
              ?taskField(call.source, 'id'),
          ],
        ),
        cites: path.startsWith('notes/records/$factKind/')
            ? {for (final cite in _cite.allMatches(text)) cite[1]!}
            : const <String>{},
      );
    } on Exception {
      // Nobody can say what is in it: closed.
      return (
        size: entry.size,
        modified: null,
        private: true,
        names: null,
        cites: const <String>{},
      );
    }
  }

  /// The index of the open notes, in place of the one the app saved.
  Future<Uint8List> _openIndex() async {
    if (_indexFresh) return _indexBytes!;
    final next = await notes.index();
    final before = _index;
    if (before == null || !sameIndexContents(before, next)) {
      _indexBytes = Uint8List.fromList(utf8.encode(jsonEncode(next.toJson())));
      _indexMade = DateTime.now();
    }
    _index = next;
    _indexFresh = true;
    return _indexBytes!;
  }

  static const _noRules =
      'This box can\'t be read online: the rule in $agentWritesPath is '
      'damaged. The user has to repair it.';

  static String? _refusal(Object? name, Map<Object?, Object?> args) =>
      switch (name) {
        'save_conversation' =>
          'Not saved: the online door does not write to the work log.',
        'rename_page' =>
          'Not renamed: over the online door a page can\'t be renamed. Ask '
              'the user to do it.',
        'add_task' || 'update_task' when args['clock'] == true =>
          'Not done: the online door does not start or stop the user\'s clock.',
        'health_report' when args['refresh'] == true =>
          'Not done: the online door does not check the pages again. Call '
              'without refresh for the last look.',
        _ => null,
      };

  static Map<String, Object> _error(String text) => {
    'content': [
      {'type': 'text', 'text': text},
    ],
    'isError': true,
  };

  /// Runs [tool], one call of `tools/call` with [params], by the rules of
  /// this door, and notes it in [onlineCallsPath].
  Future<Map<String, Object>> call(
    Object? params, {
    required String client,
    required Future<Object> Function() tool,
  }) {
    final done = _turn.then((_) async {
      final name = params is Map ? params['name'] : null;
      final args = params is Map && params['arguments'] is Map
          ? params['arguments'] as Map<Object?, Object?>
          : const <Object?, Object?>{};
      Map<String, Object> answer;
      try {
        await _look();
        final no = _refusal(name, args);
        answer = no != null
            ? _error(no)
            : _clean(
                Map<String, Object>.of(await tool() as Map<String, Object>),
                name,
                args,
              );
      } on UnreadableSettings {
        _open.clear();
        answer = _error(_noRules);
      } on FormatException {
        _open.clear();
        answer = _error(_noRules);
      } catch (error, stack) {
        stderr.writeln('anthorum mcp: $name: $error\n$stack');
        answer = _error('The tool failed.');
      }
      await _log(name, args, client, ok: answer['isError'] != true);
      return answer;
    });
    _turn = done.then((_) {}, onError: (_) {});
    return done;
  }

  /// The last look at an answer: whatever a tool read past [storage].
  Map<String, Object> _clean(
    Map<String, Object> answer,
    Object? name,
    Map<Object?, Object?> args,
  ) {
    final asked = [
      for (final value in args.values)
        if (value is String && value.trim().isNotEmpty) value.trim(),
    ]..sort((a, b) => b.length.compareTo(a.length));
    String text(String said) {
      var out = said;
      // The caller's own words, sent back, would show by what is cleaned
      // which names there are. So they go for every name.
      for (final word in asked) {
        if (answer['isError'] == true && word.length > 3) {
          out = out.replaceAll(word, '…');
        } else if (answer['isError'] == true ||
            name == 'recall' ||
            name == 'explore') {
          out = out.replaceAll('"$word"', '"…"');
        }
      }
      return _closed.clean(out);
    }

    answer['content'] = [
      for (final block in answer['content'] as List)
        {...block as Map<String, Object?>, 'text': text('${block['text']}')},
    ];
    return answer;
  }

  Future<void> _log(
    Object? name,
    Map<Object?, Object?> args,
    String client, {
    required bool ok,
  }) async {
    final cites = args['cites'];
    final ids = {
      args['id'],
      args['note'],
      args['link'],
      if (cites is List)
        for (final cite in cites)
          if (cite is String) _cite.firstMatch(cite)?[1],
      // Only ids there are: anything else could be a text or a secret.
    }.where(_allIds.contains).toList();
    final row = jsonEncode({
      'at': DateTime.now().toUtc().toIso8601String(),
      'tool': tools.contains(name) ? name : 'unknown',
      'client': client.contains(RegExp(r'[\w-]{40}')) ? 'unknown' : client,
      'notes': ids,
      'result': ok ? 'ok' : 'error',
    });
    try {
      await _raw.appendBytes(onlineCallsPath, utf8.encode('$row\n'));
    } on Object catch (error) {
      stderr.writeln('anthorum mcp: could not write $onlineCallsPath: $error');
    }
  }
}

/// The files the tools need, without the closed notes. What is not named here
/// is not there: assets, earlier versions, the indexes of other devices.
class _OnlineStorage extends ReadOnlyVaultStorage {
  _OnlineStorage(this._door, super.inner);

  final OnlineDoor _door;

  static const _hidden = [
    '_system/index',
    '_system/revisions',
    '_system/online',
  ];

  bool _sees(String path, {bool folder = false}) {
    if (path.isEmpty ||
        path == AnthorumVaultPaths.index ||
        path == AnthorumVaultPaths.settings) {
      return true;
    }
    if (_hidden.any((h) => path == h || path.startsWith('$h/'))) return false;
    final top = path.split('/').first;
    if (top == '_system' || top == 'boards') return true;
    if (!noteFolders.contains(top)) return false;
    return folder ? !_door._inClosedFolder(path) : _door.sees(path);
  }

  Never _missing(String path) => throw PathNotFoundException(
    path,
    const OSError('No such file or directory', 2),
  );

  @override
  Future<bool> exists(String path) async => await stat(path) != null;

  @override
  Future<bool> existsNow(String path) => exists(path);

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async => [
    for (final entry in await inner.list(path: path, recursive: recursive))
      if (entry.path != AnthorumVaultPaths.index &&
          _sees(entry.path, folder: entry.isDirectory))
        entry,
  ];

  @override
  Future<List<VaultStorageEntry>> listNow({
    String path = '',
    bool recursive = false,
  }) => list(path: path, recursive: recursive);

  @override
  Future<VaultStorageEntry?> stat(String path) async {
    if (path == AnthorumVaultPaths.index) {
      final bytes = await _door._openIndex();
      return VaultStorageEntry(
        path: path,
        isDirectory: false,
        size: bytes.length,
        modified: _door._indexMade,
      );
    }
    final entry = await inner.stat(path);
    return entry != null && _sees(path, folder: entry.isDirectory)
        ? entry
        : null;
  }

  @override
  Future<Uint8List> readBytes(String path) async {
    if (path == AnthorumVaultPaths.index) return _door._openIndex();
    if (!_sees(path)) _missing(path);
    final bytes = await inner.readBytes(path);
    if (path == AnthorumVaultPaths.settings) return bytes;
    Uint8List said(String text) => Uint8List.fromList(utf8.encode(text));
    if (!path.startsWith('_system/') && path.endsWith('.typ')) {
      final text = utf8.decode(bytes);
      // Closed a moment ago, after this call began.
      if (_door._turnedPrivate(path, text)) _missing(path);
      return said(_door._closed.clean(text));
    }
    if (_door._closed.isEmpty) return bytes;
    if (path.endsWith('.jsonl')) {
      final rows = StringBuffer();
      for (final line in const LineSplitter().convert(
        utf8.decode(bytes, allowMalformed: true),
      )) {
        try {
          if (_door._closed.prune([jsonDecode(line)]).value case [_]) {
            rows.writeln(line);
          }
        } on FormatException {
          // Half a row: no reader uses it.
        }
      }
      return said(rows.toString());
    }
    if (path.endsWith('.json')) {
      final Object? json;
      try {
        json = jsonDecode(utf8.decode(bytes));
      } on FormatException {
        return bytes; // The reader says so itself.
      }
      final (:value, :named) = _door._closed.prune(json);
      if (named && !path.startsWith('_system/settings/')) _missing(path);
      return named ? bytes : said(jsonEncode(value));
    }
    return bytes;
  }

  @override
  Future<Uint8List> readBytesNow(String path) => readBytes(path);

  @override
  Future<List<Uint8List>> readMany(List<String> paths) =>
      Future.wait(paths.map(readBytes));

  @override
  Stream<List<int>> openRead(String path, [int? start, int? end]) async* {
    final bytes = await readBytes(path);
    yield bytes.sublist(start ?? 0, end);
  }

  @override
  Future<String> hash(String path) async =>
      sha256.convert(await readBytes(path)).toString();
}
