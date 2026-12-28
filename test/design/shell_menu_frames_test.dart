// frame: main_more_sheet
// frame: note_page_menu
// frame: library_new_menu
//
// The menus of the app's own bars, over the whole app. With RENDER_DIR set it
// also saves PNGs with real fonts.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:anthorum/entry_visibility.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/ds.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/journal_vault.dart';
import '../support/main_places.dart';
import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

final _renderDir = Platform.environment['RENDER_DIR'];

const _list = NoteRef(
  id: 'reading-list',
  path: 'notes/reading-list.typ',
  title: 'Reading list',
  outgoingLinks: [],
);
const _mara = NoteRef(
  id: 'mara-voss',
  path: 'notes/mara-voss.typ',
  title: 'Mara Voss',
  kind: 'person',
  outgoingLinks: [],
);

Future<dynamic> _open(WidgetTester tester, Size size, Brightness mode) async {
  if (_renderDir != null) {
    await tester.runAsync(() async {
      final cache =
          '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts';
      Future<ByteData> bytes(String name) async =>
          ByteData.sublistView(File('$cache/$name').readAsBytesSync());
      await (FontLoader('Roboto')
            ..addFont(bytes('Roboto-Regular.ttf'))
            ..addFont(bytes('Roboto-Medium.ttf')))
          .load();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(bytes('MaterialIcons-Regular.otf'))).load();
    });
  }
  final (home, storage) = await openJournal(
    tester,
    size: size,
    theme: anthorumTheme(mode),
    days: {1: 'Walk by the harbour.\n'},
  );
  await storage.writeText(
    _list.path,
    'Three papers to read before the indexing review.\n',
  );
  await storage.writeText(_mara.path, '');
  home.workspace.index = VaultIndex(
    notesByPath: {
      ...(home.workspace.index as VaultIndex).notesByPath,
      _list.path: _list,
      _mara.path: _mara,
    },
    // A link, so that Graph and Linked pages have something to show.
    backlinksByTarget: {
      _list.path: [_mara.path],
    },
  );
  home.workspace.enabledExtensions.value = {'ai', 'news', 'research'};
  home.workspace.notifyListeners();
  await tester.pumpAndSettle();
  return home;
}

Future<void> _openList(WidgetTester tester, dynamic home) async {
  home.workspace.replaceNote(
    _list.path,
    'Three papers to read before the indexing review.',
  );
  home.primaryDestination = 2;
  home.workspace.notifyListeners();
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester, String name) async {
  if (_renderDir == null) return;
  await tester.runAsync(() async {
    // The whole view, with the menus over the page.
    final view = tester.binding.renderViews.first;
    final layer = view.debugLayer! as OffsetLayer;
    final image = await layer.toImage(Offset.zero & view.size);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_renderDir/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

void _expectFrame(
  WidgetTester tester,
  String frame,
  Brightness mode, {
  Set<String> underMenu = const {},
}) {
  final text = File('design/figcraft/specs/${frame}_${mode.name}.json')
      .readAsStringSync()
      .replaceAll('Tue 1 Dec', compactHumanDate(daysAgo(0)))
      .replaceAll('Mon 30 Nov', compactHumanDate(daysAgo(1)));
  final digest = frameDigest((jsonDecode(text) as Map).cast<String, Object?>());
  // A frame draws the floating button in its overlay; on the screen it is part
  // of the page under the menu, so it is checked by itself.
  for (final label in underMenu) {
    digest.overlayTexts.removeWhere((text) => text.text == label);
    expect(
      find.descendant(
        of: find.byType(FloatingActionButton),
        matching: find.text(label),
      ),
      findsOneWidget,
    );
  }
  final result = compareScreen(tester, digest, brightness: mode);
  expect(result.ok, isTrue, reason: '$frame ${mode.name}: $result');
}

void main() {
  const phone = Size(360, 800), mac = Size(1440, 900);
  for (final mode in Brightness.values) {
    testWidgets('main_more_sheet ${mode.name} frame', (tester) async {
      // Your year is a row in December and January.
      entryDay = () => DateTime(2026, 12, 28);
      addTearDown(() => entryDay = DateTime.now);
      await _open(tester, phone, mode);
      await tester.tap(mainPlace('More'));
      await tester.pumpAndSettle();
      await _save(tester, 'main_more_sheet_${mode.name}');
      _expectFrame(tester, 'main_more_sheet', mode);
      await tester.pumpWidget(const SizedBox());
    }, tags: 'extension');

    testWidgets('note_page_menu ${mode.name} frame', (tester) async {
      final home = await _open(tester, phone, mode);
      await _openList(tester, home);
      await tester.tap(find.byTooltip('Page actions'));
      await tester.pumpAndSettle();
      await _save(tester, 'note_page_menu_${mode.name}');
      _expectFrame(tester, 'note_page_menu', mode);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('library_new_menu ${mode.name} frame', (tester) async {
      await _open(tester, phone, mode);
      await tester.tap(mainPlace('Library'));
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('library-new'));
      final at = tester.getRect(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      await _save(tester, 'library_new_menu_${mode.name}');
      _expectFrame(tester, 'library_new_menu', mode, underMenu: const {'New'});
      // The menu opens over the button, not on it.
      expect(
        tester.getRect(find.text('New document')).bottom,
        lessThan(at.top),
      );
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('on a Mac window the menus stay narrow and the bar has it all', (
    tester,
  ) async {
    final home = await _open(tester, mac, Brightness.light);
    await tester.tap(mainPlace('More'));
    await tester.pumpAndSettle();
    await _save(tester, 'mac_more');
    expect(tester.getSize(find.byType(AppSheet)).width, lessThanOrEqualTo(640));
    Navigator.of(tester.element(find.byType(AppSheet))).pop();
    await tester.pumpAndSettle();
    await tester.tap(mainPlace('Library'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-new')));
    await tester.pumpAndSettle();
    await _save(tester, 'mac_new');
    expect(find.text('New page'), findsOneWidget);
    await tester.tapAt(const Offset(700, 20));
    await tester.pumpAndSettle();
    await _openList(tester, home);
    await tester.pumpAndSettle();
    home.mode = 'normal';
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    for (final tip in [
      'Add a line with the time',
      'Read or edit',
      'Add to favorites',
      'Page actions',
    ]) {
      expect(
        find.descendant(of: find.byType(AppBar), matching: find.byTooltip(tip)),
        findsOneWidget,
        reason: tip,
      );
    }
    await tester.tap(find.byTooltip('Page actions'));
    await tester.pumpAndSettle();
    await _save(tester, 'mac_page');
    // It has its own button here.
    expect(find.text('Add a line with the time'), findsNothing);
    await tester.tap(find.text('Linked pages'));
    await tester.pumpAndSettle();
    await _save(tester, 'mac_linked');
    expect(find.widgetWithText(AppBar, 'Linked pages'), findsOneWidget);
    expect(tester.getSize(find.byType(ListView).last).width, 820);
    await tester.pumpWidget(const SizedBox());
  });
}
