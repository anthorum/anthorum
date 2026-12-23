// ignore_for_file: depend_on_referenced_packages
// Persona fleet, layer 1 (docs/plans/2026-12-15-persona-test-fleet-plan.md):
// every persona walks the main screens at its own phone width, text size and
// theme; each screen is checked for tap targets, labels, contrast, overflow,
// the persona's words to avoid and its surface budget. Findings are a ratchet
// against `known_findings` in the persona file: a new one fails, a fixed one
// must be removed. PERSONA_REPORT=<dir> writes findings-<id>.json there.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/models.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_storage.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/ds/app_tile.dart';

import 'persona.dart';

Future<void> _emptyStartup() async {}

// The day the app opens on. Fixed to a date, the seeded daily stopped being
// "today" at midnight and the More sheet lost its note entries (the mama
// budget read 8 instead of the known 9 on 2026-12-16).
final _todayId = DateTime.now().toIso8601String().substring(0, 10);
final _today =
    'daily/${_todayId.substring(0, 4)}/${_todayId.substring(5, 7)}/$_todayId.typ';

String _note(String id, String title, String kind, [String body = '']) =>
    '#import "/_system/tylog.typ" as tylog\n\n'
    '#show: tylog.note.with(id: "$id", title: "$title", kind: "$kind")\n\n'
    '= $title\n\n$body';

/// Made-up seed data per purpose (no real names: public repo).
Map<String, (String, String, String, String)> _seed(String purpose) => {
  _today: (
    _todayId,
    _todayId,
    'daily',
    '- 09:10 Walked to the market\n- [ ] Call Lena about Sunday\n',
  ),
  'articles/garden.typ': ('garden', 'Winter garden tips', 'article', ''),
  'notes/lena-moreau.typ': ('lena-moreau', 'Lena Moreau', 'person', ''),
  if (purpose == 'research') ...{
    'notes/chapter-2.typ': ('chapter-2', 'Chapter 2: Method', 'project', ''),
    'notes/smith-2024.typ': ('smith-2024', 'Smith 2024', 'source', ''),
  },
};

Future<dynamic> _mount(WidgetTester tester, Persona p) async {
  final storage = _MemoryStorage();
  final seed = _seed(p.purpose);
  for (final e in seed.entries) {
    final (id, title, kind, body) = e.value;
    await storage.writeText(e.key, _note(id, title, kind, body));
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: anthorumTheme(
        p.device.theme == 'dark' ? Brightness.dark : Brightness.light,
      ),
      home: const HomeScreen(startup: _emptyStartup),
    ),
  );
  await tester.pumpAndSettle();
  final dynamic home = tester.state(find.byType(HomeScreen));
  home.workspace.vault = Vault.withStorage(storage);
  home.workspace.index = VaultIndex(
    notesByPath: {
      for (final e in seed.entries)
        e.key: NoteRef(
          id: e.value.$1,
          path: e.key,
          title: e.value.$2,
          kind: e.value.$3,
          outgoingLinks: const [],
        ),
    },
    backlinksByTarget: const {},
  );
  final source = _note(
    seed[_today]!.$1,
    seed[_today]!.$2,
    'daily',
    seed[_today]!.$4,
  );
  home.workspace.replaceNote(_today, source);
  home.sourceController.text = source;
  home.richController.loadSource(source);
  home.workspace.enabledExtensions.value = p.extensions.toSet();
  home.workspace.notifyListeners();
  await tester.pumpAndSettle();
  return home;
}

/// Text the user can read on screen right now (inside the view, not offstage).
Set<String> _visibleText(WidgetTester tester) {
  final size = tester.view.physicalSize / tester.view.devicePixelRatio;
  final view = Offset.zero & size;
  final out = <String>{};
  for (final element in find.byType(RichText, skipOffstage: true).evaluate()) {
    final box = element.renderObject;
    if (box is! RenderBox || !box.hasSize || !box.attached) continue;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    if (!rect.overlaps(view)) continue;
    final text = (element.widget as RichText).text.toPlainText().trim();
    if (text.isNotEmpty) out.add(text);
  }
  return out;
}

class _Walk {
  _Walk(this.persona);
  final Persona persona;
  final findings = <String>{};
  final counts = <String, int>{};
  final visited = <String>[];
  final seen = <String, int>{};

  void add(String kind, String screen, String detail) =>
      findings.add('$kind $screen: $detail');

  Future<void> check(WidgetTester tester, String screen) async {
    visited.add(screen);
    // The test font draws every glyph as a full em square, so text runs wider
    // than on a phone: an overflow here is a lead to confirm on the device.
    final overflow = tester.takeException();
    if (overflow != null) {
      final flex = '$overflow'.contains('RenderFlex overflowed');
      add('overflow', screen, flex ? 'RenderFlex' : '${overflow.runtimeType}');
      if (Platform.environment['PERSONA_DEBUG'] != null) _dumpOverflow(tester);
    }
    final text = _visibleText(tester);
    for (final word in persona.wordsToAvoid) {
      final re = RegExp('\\b${RegExp.escape(word)}\\b', caseSensitive: false);
      final hit = text.where(re.hasMatch).toList()..sort();
      if (hit.isNotEmpty) {
        add('word', screen, '"$word" in "${_short(hit.first)}"');
      }
    }
    // Keys stay free of counts (a calendar's cell count changes with the
    // month); the count goes to the report only.
    final guidelines = {
      'tap-target': switch (persona.device.platform) {
        'android' => (androidTapTargetGuideline, 'targets under 48 dp'),
        'ios' => (iOSTapTargetGuideline, 'targets under 44 pt'),
        // Mouse pointer: WCAG 2.2 AA target size (2.5.8), not the touch size.
        _ => (_desktopTargetGuideline, 'targets under 24 px'),
      },
      'label': (labeledTapTargetGuideline, 'targets without a label'),
      'contrast': (textContrastGuideline, 'text below WCAG contrast'),
    };
    for (final g in guidelines.entries) {
      final (guideline, what) = g.value;
      final result = await guideline.evaluate(tester);
      if (result.passed) continue;
      add(g.key, screen, what);
      counts['${g.key} $screen'] = (result.reason ?? '')
          .split('\n')
          .where((l) => l.trim().isNotEmpty)
          .length;
    }
  }

  void budget(String what, int count) {
    seen[what] = count;
    final max = persona.surfaceBudget[what];
    if (max != null && count > max) add('budget', what, '$count > $max');
  }
}

/// PERSONA_DEBUG=1: print the overflowing flex and who built it.
void _dumpOverflow(WidgetTester tester) {
  final lines = tester.binding.renderViews.first.toStringDeep().split('\n');
  for (var i = 0; i < lines.length; i++) {
    if (!lines[i].contains('OVERFLOWING')) continue;
    for (final line in lines.skip(i).take(4)) {
      debugPrint('OVERFLOW ${line.replaceAll(RegExp(r'^[\s╎│└├─]+'), '')}');
    }
  }
}

String _short(String s) {
  final one = s.replaceAll('\n', ' ');
  return one.length <= 40 ? one : '${one.substring(0, 40)}…';
}

Future<void> _walk(WidgetTester tester, Persona p, _Walk walk) async {
  // Phones get the bottom bar, wide windows (desktop) the side rail.
  final bar = find.byType(NavigationBar);
  final rail = find.byType(NavigationRail);
  final wide = bar.evaluate().isEmpty;
  final names = wide
      ? [
          for (final d in tester.widget<NavigationRail>(rail).destinations)
            (d.label as Text).data ?? '',
        ]
      : [
          for (final e in find.byType(NavigationDestination).evaluate())
            (e.widget as NavigationDestination).label,
        ];
  walk.budget('nav_destinations', names.length);
  for (var i = 0; i < names.length; i++) {
    final select = wide
        ? tester.widget<NavigationRail>(rail).onDestinationSelected!
        : tester.widget<NavigationBar>(bar).onDestinationSelected!;
    select(i);
    await tester.pumpAndSettle();
    final screen = names[i].toLowerCase();
    if (screen == 'more') {
      walk.budget('more_entries', find.byType(AppTile).evaluate().length);
      await walk.check(tester, 'more');
      final settings = find.widgetWithText(AppTile, 'Settings');
      if (settings.evaluate().isNotEmpty) {
        await tester.tap(settings);
        await tester.pumpAndSettle();
        await walk.check(tester, 'settings');
      }
      continue;
    }
    if (screen == 'library') {
      final menu = find.byKey(const Key('kind-menu'));
      await tester.tap(menu);
      await tester.pumpAndSettle();
      final labels = [
        for (final item in tester.widgetList<MenuItemButton>(
          find.byType(MenuItemButton),
        ))
          (item.child as Text).data!,
      ];
      walk.budget('library_tabs', labels.length);
      for (final label in labels) {
        final item = find.byKey(ValueKey('library-kind-$label'));
        if (item.evaluate().isEmpty) {
          await tester.tap(menu);
          await tester.pumpAndSettle();
        }
        await tester.ensureVisible(item);
        await tester.tap(item);
        await tester.pumpAndSettle();
        await walk.check(tester, 'library/${label.toLowerCase()}');
      }
      continue;
    }
    await walk.check(tester, screen);
  }
}

const _desktopTargetGuideline = MinimumTapTargetGuideline(
  size: Size(24, 24),
  link: 'https://www.w3.org/WAI/WCAG22/Understanding/target-size-minimum',
);

TargetPlatform _platform(String name) => switch (name) {
  'ios' => TargetPlatform.iOS,
  'macos' => TargetPlatform.macOS,
  'windows' => TargetPlatform.windows,
  'linux' => TargetPlatform.linux,
  _ => TargetPlatform.android,
};

void main() {
  final personas = Persona.loadAll();
  for (final p in personas) {
    testWidgets(
      'persona ${p.id}: main screens at ${p.device.widthDp.toInt()} dp, '
      'text ${p.device.textScale}x, ${p.device.theme}',
      (tester) async {
        tester.view.physicalSize = Size(p.device.widthDp, p.device.heightDp);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = p.device.textScale;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final handle = tester.ensureSemantics();
        final walk = _Walk(p);
        await _mount(tester, p);
        await _walk(tester, p, walk);
        handle.dispose();
        await tester.pumpWidget(const SizedBox());
        // Debounces and toasts started on the way (search, snack bars) end here.
        await tester.pump(const Duration(minutes: 1));

        final report = Platform.environment['PERSONA_REPORT'];
        if (report != null) {
          Directory(report).createSync(recursive: true);
          File('$report/findings-${p.id}.json').writeAsStringSync(
            const JsonEncoder.withIndent(' ').convert({
              'persona': p.id,
              'device': {
                'width_dp': p.device.widthDp,
                'text_scale': p.device.textScale,
                'theme': p.device.theme,
              },
              'findings': (walk.findings.toList()..sort()),
              'counts': walk.counts,
              'seen': walk.seen,
              'visited': walk.visited,
            }),
          );
        }
        final fresh = walk.findings.difference(p.knownFindings).toList()
          ..sort();
        final fixed = p.knownFindings.difference(walk.findings).toList()
          ..sort();
        expect(
          fresh,
          isEmpty,
          reason:
              'new findings for ${p.id}: fix them or add them to '
              'known_findings in ${p.file}',
        );
        expect(
          fixed,
          isEmpty,
          reason: 'fixed: remove from known_findings in ${p.file}',
        );
      },
      variant: TargetPlatformVariant.only(_platform(p.device.platform)),
    );
  }
}

class _MemoryStorage extends VaultStorage {
  final Map<String, Uint8List> _files = {};
  final Set<String> _directories = {''};

  @override
  Future<void> createDirectory(String path) async {
    if (path.isEmpty) return;
    final parts = path.split('/');
    for (var i = 1; i <= parts.length; i++) {
      _directories.add(parts.take(i).join('/'));
    }
  }

  @override
  Future<void> delete(String path) async =>
      _files.removeWhere((key, _) => key == path || key.startsWith('$path/'));

  @override
  Future<bool> exists(String path) async =>
      _files.containsKey(path) || _directories.contains(path);

  @override
  Future<String> hash(String path) async =>
      sha256.convert(_files[path]!).toString();

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    final prefix = path.isEmpty ? '' : '$path/';
    bool included(String candidate) =>
        candidate.startsWith(prefix) &&
        candidate != path &&
        (recursive || !candidate.substring(prefix.length).contains('/'));
    return [
      for (final directory in _directories)
        if (included(directory))
          VaultStorageEntry(path: directory, isDirectory: true),
      for (final entry in _files.entries)
        if (included(entry.key))
          VaultStorageEntry(
            path: entry.key,
            isDirectory: false,
            size: entry.value.length,
            modified: DateTime.utc(2026, 12, 15),
          ),
    ];
  }

  @override
  Future<Uint8List> readBytes(String path) async => _files[path]!;

  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final bytes = _files[path];
    if (bytes != null) {
      return VaultStorageEntry(
        path: path,
        isDirectory: false,
        size: bytes.length,
        modified: DateTime.utc(2026, 12, 15),
      );
    }
    return _directories.contains(path)
        ? VaultStorageEntry(path: path, isDirectory: true)
        : null;
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    final slash = path.lastIndexOf('/');
    if (slash > 0) await createDirectory(path.substring(0, slash));
    _files[path] = Uint8List.fromList(bytes);
  }
}
