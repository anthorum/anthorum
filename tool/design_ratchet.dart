import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

Object? _canon(Object? v) => v is Map
    ? {for (final k in (v.keys.map((k) => '$k').toList()..sort())) k: _canon(v[k])}
    : v is List
        ? [for (final e in v) _canon(e)]
        : v;

/// sha256 hex of the canonical JSON (keys sorted at every level) of the light spec followed by the dark spec.
String specHash(Map<String, Object?> light, Map<String, Object?> dark) =>
    sha256.convert(utf8.encode('${jsonEncode(_canon(light))}\n${jsonEncode(_canon(dark))}')).toString();

Map<String, Map<String, Object?>> _frames(Map<String, Object?> screens) =>
    ((screens['frames'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', (v as Map).cast<String, Object?>()));

Map<String, Object?> _baseline(Map<String, Object?> screens) =>
    ((screens['baseline'] as Map?) ?? const {}).cast<String, Object?>();

/// covered, manual and total known-drift counts of the frames (pending frames are not counted).
Map<String, int> _counts(Map<String, Map<String, Object?>> frames) {
  var covered = 0, manual = 0, drift = 0;
  for (final f in frames.values) {
    if (f['status'] == 'covered') covered++;
    if (f['status'] == 'manual') manual++;
    if (f['status'] != 'pending') drift += ((f['knownDrift'] as List?) ?? const []).length;
  }
  return {'covered': covered, 'manual': manual, 'drift': drift};
}

/// Violations of the ratchet; empty means ok. [screens] is the decoded design/screens.json,
/// [specHashes] frame -> specHash for every frame that has spec files, [readTest] returns the text of a test file or null.
List<String> checkRatchet({
  required Map<String, Object?> screens,
  required Map<String, String> specHashes,
  required String? Function(String testPath) readTest,
}) {
  final out = <String>[];
  final frames = _frames(screens);
  final base = _baseline(screens);
  final baseHashes = ((base['hashes'] as Map?) ?? const {}).cast<String, Object?>();
  for (final id in specHashes.keys) {
    if (!frames.containsKey(id)) out.add('frame $id has no entry in design/screens.json');
  }
  for (final e in frames.entries) {
    final id = e.key, f = e.value, status = f['status'];
    if (status == 'pending') continue;
    if (status != 'covered' && status != 'manual') {
      out.add('frame $id has unknown status $status');
      continue;
    }
    if (status == 'covered' && !specHashes.containsKey(id)) out.add('frame $id has no spec files');
    if (status == 'manual' && '${f['reason'] ?? ''}'.trim().isEmpty) {
      out.add('frame $id is manual without a reason');
    }
    if (status == 'covered') {
      final path = f['test'];
      final text = path is String ? readTest(path) : null;
      if (path is! String) {
        out.add('frame $id is covered but names no test');
      } else if (text == null) {
        out.add('frame $id: test $path is not readable');
      } else if (!text.contains(id)) {
        out.add('frame $id: test $path does not name the frame');
      }
      if (specHashes.containsKey(id) && baseHashes[id] != specHashes[id]) {
        out.add('frame $id changed since its screen last matched: rerun its test, then dart run tool/screen_lists.dart');
      }
    }
    final reasons = ((f['driftReasons'] as Map?) ?? const {}).cast<String, Object?>();
    for (final t in (f['knownDrift'] as List?) ?? const []) {
      final r = '${reasons[t] ?? ''}';
      if (!r.startsWith('screen:') && !r.startsWith('frame:')) {
        out.add('frame $id: known drift "$t" needs a "screen:" or "frame:" reason');
      }
    }
  }
  final c = _counts(frames);
  final b = {for (final k in c.keys) k: (base[k] as int?) ?? 0};
  if (c['covered']! < b['covered']!) out.add('covered count ${c['covered']} is below baseline ${b['covered']}');
  if (c['manual']! > b['manual']!) out.add('manual count ${c['manual']} is above baseline ${b['manual']}');
  if (c['drift']! > b['drift']!) out.add('drift count ${c['drift']} is above baseline ${b['drift']}');
  return out;
}

/// The `baseline` block after an update; throws StateError when it would be worse than the stored one.
/// [removed] covered frames went away with their specs.
Map<String, Object?> updatedBaseline({
  required Map<String, Object?> screens,
  required Map<String, String> specHashes,
  int removed = 0,
}) {
  final frames = _frames(screens);
  final c = _counts(frames);
  final base = _baseline(screens);
  int old(String k) => (base[k] as int?) ?? 0;
  // A new covered frame (no stored hash yet) may admit the drift it starts with.
  final storedHashes = ((base['hashes'] as Map?) ?? const {}).cast<String, Object?>();
  var admitted = 0;
  for (final e in frames.entries) {
    if (e.value['status'] == 'covered' && !storedHashes.containsKey(e.key)) {
      admitted += ((e.value['knownDrift'] as List?) ?? const []).length;
    }
  }
  if (c['covered']! < old('covered') - removed || c['manual']! > old('manual') || c['drift']! > old('drift') + admitted) {
    throw StateError('baseline would get worse: $c against covered ${old('covered')}, manual ${old('manual')}, drift ${old('drift')}');
  }
  return {
    ...c,
    'hashes': {
      for (final e in frames.entries)
        if (e.value['status'] == 'covered' && specHashes.containsKey(e.key)) e.key: specHashes[e.key]!,
    },
  };
}

/// frame -> specHash for every frame with a light and a dark spec.
Map<String, String> readSpecHashes() {
  Map<String, Object?> read(File file) => (jsonDecode(file.readAsStringSync()) as Map).cast<String, Object?>();
  final hashes = <String, String>{};
  for (final f in Directory('design/figcraft/specs').listSync().whereType<File>()) {
    final name = f.uri.pathSegments.last;
    if (!name.endsWith('_light.json')) continue;
    final dark = File('${f.path.substring(0, f.path.length - '_light.json'.length)}_dark.json');
    if (!dark.existsSync()) continue;
    hashes[name.substring(0, name.length - '_light.json'.length)] = specHash(read(f), read(dark));
  }
  return hashes;
}
