// frames: project_vault_sheet
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/widgets/project_vault_sheet.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/project_vault.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

const _shed = NoteRef(
  id: 'shed',
  path: 'notes/shed.typ',
  title: 'Garden shed',
  kind: 'project',
  outgoingLinks: [],
);

const _choice = ProjectChoice(
  _shed,
  [
    ProjectPart('notes/shed.typ', 'Garden shed', goes: true),
    ProjectPart(
      'notes/roof.typ',
      'Roof ideas',
      goes: true,
      files: {'assets/a.png', 'assets/b.png', 'assets/c.png'},
    ),
    ProjectPart(
      'notes/ada.typ',
      'Ada Lovelace',
      goes: false,
      why: 'linked from its page',
      files: {'assets/d.png'},
    ),
  ],
  [],
  2,
);

/// "Move to its own vault" on a project's page, against its FigCraft frame.
void main() {
  Future<Future<ProjectMove?>> open(
    WidgetTester tester, {
    Brightness brightness = Brightness.light,
    List<String> devices = const ['Pixel 8'],
    bool nextcloud = false,
    ProjectChoice choice = _choice,
  }) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late BuildContext page;
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(brightness),
        home: Builder(
          builder: (context) {
            page = context;
            return const Scaffold();
          },
        ),
      ),
    );
    final asked = showAppSheet<ProjectMove>(
      page,
      isScrollControlled: true,
      builder: (_) => ProjectVaultSheet(
        choice: choice,
        devices: devices,
        nextcloud: nextcloud,
      ),
    );
    await tester.pumpAndSettle();
    return asked;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final finder = find.byKey(ValueKey(key));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  for (final brightness in Brightness.values) {
    testWidgets('project_vault_sheet ${brightness.name} frame', (tester) async {
      await open(tester, brightness: brightness);
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/project_vault_sheet_${brightness.name}.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      final result = compareScreen(
        tester,
        frameDigest(spec),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
    });
  }

  testWidgets('Move gives what is ticked; the project itself always goes', (
    tester,
  ) async {
    final asked = await open(tester);
    await tap(tester, 'part-notes/shed.typ');
    await tap(tester, 'part-notes/roof.typ');
    await tap(tester, 'part-notes/ada.typ');
    expect(find.text('The picture or file on them goes too.'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('project-vault-name')),
      ' Shed ',
    );
    await tap(tester, 'project-vault-go');
    final move = (await asked)!;
    expect(move.name, 'Shed');
    expect(move.paths, {'notes/shed.typ', 'notes/ada.typ'});
    expect(move.keep, isFalse);
    expect(move.offer, isTrue);
  });

  testWidgets('keeping the original makes it a copy', (tester) async {
    final asked = await open(tester, devices: const [], nextcloud: true);
    expect(find.byKey(const Key('project-vault-offer')), findsNothing);
    expect(
      find.text(
        'The new vault is not on Nextcloud until you connect it there.',
      ),
      findsOneWidget,
    );
    await tap(tester, 'project-vault-keep');
    expect(find.text('Copy 2 pages'), findsOneWidget);
    await tap(tester, 'project-vault-go');
    final move = (await asked)!;
    expect(move.keep, isTrue);
    expect(move.offer, isFalse);
  });

  testWidgets('a vault needs a name, and a long list opens on a tap', (
    tester,
  ) async {
    unawaited(
      await open(
        tester,
        choice: ProjectChoice(
          _shed,
          [
            _choice.pages.first,
            for (var i = 0; i < 9; i++)
              ProjectPart('notes/p$i.typ', 'Page $i', goes: true),
          ],
          const [],
          0,
        ),
      ),
    );
    expect(find.text('Page 8'), findsNothing);
    await tester.ensureVisible(find.text('Show all 10'));
    await tester.tap(find.text('Show all 10'));
    await tester.pumpAndSettle();
    expect(find.text('Page 8'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('project-vault-name')), ' ');
    await tester.pump();
    final go = tester.widget<FilledButton>(
      find.byKey(const Key('project-vault-go')),
    );
    expect(go.onPressed, isNull);
  });

  testWidgets('the line over the page opens the vault when it is here', (
    tester,
  ) async {
    var opened = 0;
    Future<void> show(VoidCallback? onOpen) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OwnVaultLine(name: 'Shed', onOpen: onOpen),
        ),
      ),
    );
    await show(() => opened++);
    await tester.tap(find.byKey(const Key('open-own-vault')));
    expect(opened, 1);
    await show(null);
    expect(find.byKey(const Key('open-own-vault')), findsNothing);
    expect(find.textContaining('It is not on this device'), findsOneWidget);
  });
}
