import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/settings/settings_catalog.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/report.dart' show withPaper;
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_core/src/vault.dart'
    show legacyManagedTheme, legacyManagedThemeV2, legacyManagedThemeV2a;
import '../support/temp_dir.dart';

void main() {
  test(
    'managed theme upgrades v1 and v2 but preserves edited themes',
    () async {
      final root = await Directory.systemTemp.createTemp('tylog-theme-');
      addTearDown(() => deleteTempDir(root));
      final vault = Vault(root);
      await vault.ensureCreated();
      final theme = File('${root.path}/_system/theme.typ');
      final current = await theme.readAsString();
      expect(current, startsWith('// tylog-theme-version: 3'));
      // Real vault copies carry one trailing newline less than the bundle.
      for (final legacy in [
        legacyManagedTheme,
        legacyManagedTheme.trimRight(),
        legacyManagedThemeV2,
        legacyManagedThemeV2.trimRight(),
        legacyManagedThemeV2a,
        legacyManagedThemeV2a.trimRight(),
      ]) {
        await theme.writeAsString(legacy);
        await vault.ensureCreated();
        expect(await theme.readAsString(), current);
      }
      for (final edited in [
        '$legacyManagedTheme// custom\n',
        '$legacyManagedThemeV2// custom\n',
        '$current// custom\n',
      ]) {
        await theme.writeAsString(edited);
        await vault.ensureCreated();
        expect(await theme.readAsString(), edited);
      }
    },
  );

  test('PDF paper defaults to A4 and saves in the existing registry', () async {
    final root = await Directory.systemTemp.createTemp('tylog-paper-');
    addTearDown(() => deleteTempDir(root));
    final registry = VaultRegistry(File('${root.path}/vaults.json'), [], '');
    expect(registry.pdfPaper, 'a4');
    await registry.setPdfPaper('us-letter');
    final saved = jsonDecode(await registry.file.readAsString()) as Map;
    expect(saved['pdfPaper'], 'us-letter');
    expect(saved['themeMode'], 'system');
  });

  testWidgets('PDF page size offers all four papers and reports selection', (
    tester,
  ) async {
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsSheet(
            entries: settingsSearchEntries,
            vaultPath: '/vault',
            syncStatusSubtitle: 'Offline',
            onNextcloud: () {},
            vaultCount: 1,
            themeMode: ThemeMode.system,
            onThemeModeChanged: (_) {},
            onManageVaults: () {},
            onEnableReminders: () async {},
            onMigrateEntityTypes: () async {},
            onStripImportNoise: () async {},
            onImportVault: () async {},
            onInstallModule: () async {},
            onPdfPaperChanged: (paper) => selected = paper,
          ),
        ),
      ),
    );
    await tester.tap(find.text('General'));
    await tester.pumpAndSettle();
    expect(find.text('PDF page size'), findsOneWidget);
    final dropdown = tester.widget<DropdownButton<String>>(
      find.byType(DropdownButton<String>),
    );
    expect(dropdown.value, 'a4');
    expect(dropdown.items!.map((item) => item.value), [
      'a4',
      'us-letter',
      'a5',
      'us-legal',
    ]);
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Letter').last);
    await tester.pumpAndSettle();
    expect(selected, 'us-letter');
    expect(
      tester
          .widget<DropdownButton<String>>(find.byType(DropdownButton<String>))
          .value,
      'us-letter',
    );
  });

  final hasTypst = Process.runSync('which', ['typst']).exitCode == 0;
  for (final (label, inputs, width, height) in [
    ('default A4', <String>[], 595.276, 841.89),
    ('continuous preview', ['tylog-page-width=360'], 360.0, null),
    ('Letter export', ['tylog-paper=us-letter'], 612.0, 792.0),
  ]) {
    test('theme compiles $label with expected page dimensions', () async {
      final root = await Directory.systemTemp.createTemp('tylog-layout-');
      addTearDown(() => deleteTempDir(root));
      await File('typst/vault/theme.typ').copy('${root.path}/theme.typ');
      await File('${root.path}/note.typ').writeAsString(
        '#import "theme.typ": document\n#show: document\n'
        '${List.filled(height == null ? 100 : 1, 'A paragraph of text.\n\n').join()}',
      );
      final result = Process.runSync('typst', [
        'compile',
        '--root',
        root.path,
        for (final input in inputs) ...['--input', input],
        '${root.path}/note.typ',
        '${root.path}/page-{n}.svg',
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final pages = root
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.svg'))
          .toList();
      expect(pages, hasLength(1));
      final svg = await pages.single.readAsString();
      if (inputs.isEmpty) {
        await File('${root.path}/theme.typ').writeAsString(legacyManagedTheme);
        final legacy = Process.runSync('typst', [
          'compile',
          '--root',
          root.path,
          '${root.path}/note.typ',
          '${root.path}/legacy.svg',
        ]);
        expect(legacy.exitCode, 0, reason: '${legacy.stderr}');
        expect(await File('${root.path}/legacy.svg').readAsString(), svg);
      }

      final dimensions = RegExp(
        r'<svg[^>]*width="([\d.]+)pt"[^>]*height="([\d.]+)pt"',
      ).firstMatch(svg)!;
      expect(double.parse(dimensions[1]!), closeTo(width, 0.01));
      if (height != null) {
        expect(double.parse(dimensions[2]!), closeTo(height, 0.01));
      } else {
        expect(double.parse(dimensions[2]!), greaterThan(841.89));
      }
    }, skip: !hasTypst ? 'Host Typst CLI unavailable' : false);
  }

  test(
    'a note without the template still exports at the chosen paper',
    () async {
      final root = await Directory.systemTemp.createTemp('tylog-plain-');
      addTearDown(() => deleteTempDir(root));
      await File('${root.path}/note.typ').writeAsString(
        withPaper('= Plain note\nNo tylog.note template here.\n', 'us-letter'),
      );
      final result = Process.runSync('typst', [
        'compile',
        '${root.path}/note.typ',
        '${root.path}/page.svg',
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final svg = await File('${root.path}/page.svg').readAsString();
      final dimensions = RegExp(
        r'<svg[^>]*width="([\d.]+)pt"[^>]*height="([\d.]+)pt"',
      ).firstMatch(svg)!;
      expect(double.parse(dimensions[1]!), closeTo(612, 0.01));
      expect(double.parse(dimensions[2]!), closeTo(792, 0.01));
    },
    skip: !hasTypst ? 'Host Typst CLI unavailable' : false,
  );
}
