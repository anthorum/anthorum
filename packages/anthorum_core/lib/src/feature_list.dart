// The one list of features (FAST.57), design/features.json: which files,
// screens and guides belong to a feature. Tests, settings and vault folders
// are read from the code, so nobody keeps them by hand.

import 'dart:convert';

import 'dead_code.dart';
import 'file_users.dart';

/// One feature. A folder in [files] ends in `/`.
typedef Feature = ({
  String id,
  String name,
  List<String> also,
  String group,
  String? extension,
  String where,
  List<String> surfaces,
  List<String> guides,
  List<String> files,
});

/// The groups a feature can be in: always there, switched on by the user, or
/// what carries the others.
const featureGroups = {'core', 'extension', 'shared'};

final _setting = RegExp(r'''\bsettings\??\[['"](\w+)['"]\]''');
final _vaultPath = RegExp(r'''['"]((?:_system|\.anthorum)/[\w@./-]*[\w@/])''');

class FeatureList {
  FeatureList(this.features) {
    for (final f in features) {
      for (final entry in f.files) {
        (_places[entry] ??= []).add(f.id);
      }
    }
  }

  factory FeatureList.parse(String json) {
    final all = (jsonDecode(json) as Map)['features'] as Map;
    List<String> texts(Object? value) =>
        (value as List? ?? const []).cast<String>();
    return FeatureList([
      for (final e in all.entries)
        if (e.value case final Map f)
          (
            id: e.key as String,
            name: f['name'] as String,
            also: texts(f['also']),
            group: f['group'] as String,
            extension: f['extension'] as String?,
            where: f['where'] as String? ?? '',
            surfaces: texts(f['surfaces']),
            guides: texts(f['guides']),
            files: texts(f['files']),
          ),
    ]);
  }
  final List<Feature> features;
  final _places = <String, List<String>>{};

  /// The id of the feature [path] belongs to: the longest entry that fits.
  String? of(String path) {
    if (_places[path] case final ids?) return ids.first;
    for (
      var end = path.lastIndexOf('/');
      end > 0;
      end = path.lastIndexOf('/', end - 1)
    ) {
      if (_places[path.substring(0, end + 1)] case final ids?) return ids.first;
    }
    return null;
  }

  /// The features [what] names: an id, a name, another name or the extension.
  List<Feature> named(String what) {
    String plain(String s) =>
        s.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
    final want = plain(what);
    bool is_(String? s) => s != null && plain(s) == want;
    final exact = features
        .where((f) => is_(f.id) || is_(f.name) || f.also.any(is_))
        .toList();
    if (exact.isNotEmpty) return exact;
    final extension = features.where((f) => is_(f.extension)).toList();
    if (extension.isNotEmpty || want.isEmpty) return extension;
    return features.where((f) => plain(f.name).contains(want)).toList();
  }

  /// What is wrong with the list: a code file, one of [surfaces] or a guide
  /// without its place, or two places for one thing. [guides] maps a document
  /// to its text.
  List<String> problems({
    required Iterable<String> code,
    required Set<String> surfaces,
    required String? Function(String path) guides,
  }) {
    const list = 'design/features.json';
    final out = <String>[
      for (final path in code)
        if (of(path) == null)
          '$path is in no feature: write "Feature: <id>" in a comment at its top '
              'and run dart run tool/screen_lists.dart',
      for (final e in _places.entries)
        if (e.value.length > 1) '${e.key} is in ${e.value.join(' and ')}',
    ];
    final owners = <String, String>{};
    for (final f in features) {
      if (!featureGroups.contains(f.group)) {
        out.add('${f.id}: the group ${f.group} is not one of $featureGroups');
      }
      if (f.extension != null && f.group == 'shared') {
        out.add('${f.id}: a shared part has no extension');
      }
      for (final s in f.surfaces) {
        if (!surfaces.contains(s)) {
          out.add('${f.id}: no surface "$s" in design/surface_map.json');
        }
        final other = owners[s];
        if (other != null) out.add('The surface "$s" is in $other and ${f.id}');
        owners[s] = f.id;
      }
      for (final guide in f.guides) {
        final [path, ...heading] = guide.split('#');
        final text = guides(path);
        if (text == null) {
          out.add('${f.id}: there is no guide $path');
        } else if (heading.isNotEmpty &&
            !RegExp(
              '^#+ ${RegExp.escape(heading.join('#'))}\$',
              multiLine: true,
            ).hasMatch(text)) {
          out.add('${f.id}: $path has no heading "${heading.join('#')}"');
        }
      }
    }
    for (final s in surfaces.difference(owners.keys.toSet())) {
      out.add('The surface "$s" is in no feature: add it in $list');
    }
    return out;
  }

  /// All features, one line each. [code] are the paths of the code files.
  String overview(Iterable<String> code) {
    final count = <String?, int>{};
    for (final path in code) {
      count.update(of(path), (n) => n + 1, ifAbsent: () => 1);
    }
    return [
      for (final f in features)
        '${f.id}\t${f.extension ?? f.group}\t${count[f.id] ?? 0} files\t'
            '${f.name}',
      if (count[null] case final n?) '-\t-\t$n files\tin no feature',
    ].join('\n');
  }

  /// All that belongs to [feature]. [lines] are the code files with their
  /// length, [pages] the screens with their surface (surface_map.json).
  String describe(
    Feature feature, {
    required Map<String, int> lines,
    required Map<String, String> pages,
    required FileUsers users,
  }) {
    final own = lines.keys.where((p) => of(p) == feature.id).toList()..sort();
    final settings = <String>{}, folders = <String>{}, tests = <String>{};
    for (final path in own) {
      final text = users.text!(path) ?? '';
      settings.addAll(_setting.allMatches(text).map((m) => m[1]!));
      folders.addAll(_vaultPath.allMatches(text).map((m) => m[1]!));
      tests.addAll(users.of(path).where(isTestPath));
    }
    final out = [
      '${feature.name} (${feature.id})',
      feature.extension == null
          ? feature.group
          : 'extension ${feature.extension}',
      if (feature.where.isNotEmpty) 'where: ${feature.where}',
    ];
    void list(String title, Iterable<String> values) {
      out.add('$title: ${values.isEmpty ? 'none' : values.length}');
      out.addAll(values.map((v) => '  $v'));
    }

    final total = own.fold(0, (n, p) => n + lines[p]!);
    list('files ($total lines)', own.map((p) => '$p  ${lines[p]}'));
    list('surfaces', feature.surfaces);
    list('screens', [
      for (final e in pages.entries)
        if (feature.surfaces.contains(e.value)) e.key,
    ]);
    list('settings keys', settings.toList()..sort());
    list('vault paths', folders.toList()..sort());
    list('workers', own.where((p) => p.endsWith('_worker.py')));
    list('guides', feature.guides);
    list('tests', tests.toList()..sort());
    return out.join('\n');
  }
}
