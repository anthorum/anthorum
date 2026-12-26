import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/atlas.dart';
import 'package:anthorum/atlas_views.dart';
import 'package:anthorum_core/storage.dart';

class _MemStorage extends Fake implements VaultStorage {
  final files = <String, String>{};

  @override
  Future<bool> exists(String path) async => files.containsKey(path);

  @override
  Future<String> readText(String path) async => files[path]!;

  @override
  Future<void> createDirectory(String path) async {}

  @override
  Future<void> writeText(String path, String value) async =>
      files[path] = value;
}

void main() {
  test('defaults to the standard Timeline window and Neighbourhood depth', () {
    const state = AtlasState();
    expect(state.windowDays, 45);
    expect(state.depth, 2);
    expect(atlasWindows, [7, 30, 45, 90]);
    expect(atlasDepths, [1, 2, 3]);
  });

  test(
    'copyWith changes each value independently and keeps both by default',
    () {
      const state = AtlasState(windowDays: 30, depth: 1);
      final dynamic dynamicState = state;
      final windowChanged = dynamicState.copyWith(windowDays: 7) as AtlasState;
      expect(windowChanged.windowDays, 7);
      expect(windowChanged.depth, 1);
      final depthChanged = dynamicState.copyWith(depth: 3) as AtlasState;
      expect(depthChanged.windowDays, 30);
      expect(depthChanged.depth, 3);
      final unchanged = dynamicState.copyWith() as AtlasState;
      expect(unchanged.windowDays, 30);
      expect(unchanged.depth, 1);
    },
  );

  test('graphKey includes window and depth and is stable for equal states', () {
    const baseline = AtlasState();
    expect(baseline.graphKey, AtlasState().graphKey);
    expect(baseline.graphKey, isNot(const AtlasState(windowDays: 30).graphKey));
    expect(baseline.graphKey, isNot(const AtlasState(depth: 3).graphKey));
  });

  test('window and depth do not count as active filters', () {
    expect(const AtlasState(windowDays: 7, depth: 3).activeFilters, 0);
  });

  test('saved views round-trip the window and depth JSON values', () async {
    final storage = _MemStorage();
    await writeAtlasViews(storage, const [
      AtlasView(name: 'Timeline', state: AtlasState(windowDays: 7, depth: 3)),
    ]);
    final json = jsonDecode(storage.files[atlasViewsPath]!) as Map;
    final row = (json['views'] as List).single as Map;
    expect(row['window_days'], 7);
    expect(row['depth'], 3);
    final view = (await readAtlasViews(storage)).single;
    expect(view.state.windowDays, 7);
    expect(view.state.depth, 3);
  });

  test(
    'old and invalid saved values use defaults and preserve unknown keys',
    () async {
      final storage = _MemStorage();
      storage.files[atlasViewsPath] = jsonEncode({
        'schema': 1,
        'views': [
          {'name': 'Old', 'note': 'keep me'},
          {'name': 'Bad', 'window_days': 0, 'depth': 9},
          {'name': 'Wrong types', 'window_days': 'x', 'depth': 'x'},
        ],
      });
      final views = await readAtlasViews(storage);
      expect(views.map((view) => view.name), ['Old', 'Bad', 'Wrong types']);
      for (final view in views) {
        expect(view.state.windowDays, 45);
        expect(view.state.depth, 2);
      }
      expect(views.first.extra, {'note': 'keep me'});
    },
  );
}
