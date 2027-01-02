import 'dart:convert';
import 'dart:io';

import 'package:anthorum/page_versions.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/widgets/page_versions_page.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/page_versions.dart';
import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// The frame with its days moved to the ones that the test's versions have.
Map<String, Object?> _spec(String frame, Brightness brightness) {
  final days = {
    'Mon 21 Dec': compactHumanDate(versionDay(5)),
    'Sat 19 Dec': compactHumanDate(versionDay(7)),
    '21 Dec': dayMonth(versionDay(5)),
  };
  // In one pass: on 28 December seven days ago is 21 December itself.
  final text = File('design/figcraft/specs/${frame}_${brightness.name}.json')
      .readAsStringSync()
      .replaceAllMapped(RegExp(days.keys.join('|')), (day) => days[day[0]]!);
  return (jsonDecode(text) as Map).cast<String, Object?>();
}

/// Older versions of a page against its FigCraft frames.
void _check(
  WidgetTester tester,
  String frame,
  Brightness brightness, {
  bool pageText = false,
}) {
  final spec = _spec(frame, brightness);
  if (pageText) {
    // The reading view draws the whole page as one rich text.
    for (final line in frameDigest({
      ...spec,
      'top': [],
      'bottom': [],
      'overlay': [],
    }).texts) {
      if (line.text == '•') continue;
      expect(find.textContaining(line.text, findRichText: true), findsWidgets);
    }
    spec['body'] = <Object?>[];
  }
  final result = compareScreen(
    tester,
    frameDigest(spec),
    brightness: brightness,
  );
  expect(result.ok, isTrue, reason: '$frame: $result');
}

Future<void> _pump(
  WidgetTester tester,
  Brightness brightness,
  Widget home, {
  Size size = const Size(360, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(theme: anthorumTheme(brightness), home: home),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('page_versions ${brightness.name} frame', (tester) async {
      await _pump(tester, brightness, gardenVersionsPage());
      _check(tester, 'page_versions', brightness);
    });

    testWidgets('page_version ${brightness.name} frame', (tester) async {
      await _pump(tester, brightness, gardenVersionPage());
      _check(tester, 'page_version', brightness);

      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      _check(tester, 'page_version_lines', brightness);
    });

    testWidgets('page_version_words ${brightness.name} frame', (tester) async {
      await _pump(tester, brightness, gardenWordsPage());
      _check(tester, 'page_version_words', brightness);

      final bold = <String>[];
      for (final text in tester.widgetList<Text>(find.byType(Text))) {
        text.textSpan?.visitChildren((span) {
          if (span is TextSpan && span.style?.fontWeight == FontWeight.w700) {
            bold.add(span.text!);
          }
          return true;
        });
      }
      expect(bold, ['May', 'April']);
    });

    testWidgets('page_version_whole ${brightness.name} frame', (tester) async {
      await _pump(tester, brightness, gardenVersionPage());
      await tester.tap(find.byTooltip('Show the whole page'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Show what changed'), findsOneWidget);
      _check(tester, 'page_version_whole', brightness, pageText: true);
    });

    testWidgets('page_version_restored ${brightness.name} frame', (
      tester,
    ) async {
      // The notice over a page; the way there is in
      // test/app_shell/page_versions_flow_test.dart.
      final old = gardenVersions()[2];
      await _pump(
        tester,
        brightness,
        Scaffold(
          appBar: AppBar(title: const Text('Garden plan')),
          body: AnthorumReadView(source: old.body),
        ),
      );
      showUndoSnack(
        tester.element(find.byType(AnthorumReadView)),
        'Brought back ${shortStamp(old.at.toIso8601String())}',
        () {},
      );
      await tester.pumpAndSettle();
      _check(tester, 'page_version_restored', brightness, pageText: true);
    });

    testWidgets('page_versions_desktop ${brightness.name} frame', (
      tester,
    ) async {
      await _pump(
        tester,
        brightness,
        gardenVersionsPage(),
        size: const Size(1280, 800),
      );
      await tester.tap(find.text('18:40'));
      await tester.pumpAndSettle();
      final (list, version) = _panes(brightness);
      for (final pane in [list, version]) {
        final result = compareScreen(tester, pane, brightness: brightness);
        expect(result.ok, isTrue, reason: '$result');
      }
    });
  }

  testWidgets('hands over the version, or only the ticked lines', (
    tester,
  ) async {
    PageVersionChoice? chosen;
    await _pump(
      tester,
      Brightness.light,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => chosen = await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => gardenVersionsPage()),
          ),
          child: const Text('Open'),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('18:40'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bring back 2 lines'));
    await tester.pumpAndSettle();
    expect(chosen?.lines, 2);
    expect(chosen?.body, contains('Tomatoes'));
    expect(chosen?.body, contains('Order seeds'));
    expect(chosen?.body, isNot(contains('Water early')));

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('18:40'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bring back this version'));
    await tester.pumpAndSettle();
    expect(chosen?.lines, isNull);
    expect(chosen?.body, gardenVersions()[2].body);
  });

  testWidgets('a page without older versions says so', (tester) async {
    await _pump(
      tester,
      Brightness.light,
      PageVersionsPage(
        title: 'New page',
        now: 'Text\n',
        load: () async => [
          PageVersion(at: DateTime.utc(2026, 12), body: 'Text\n'),
        ],
        reader: Text.new,
      ),
    );
    expect(find.text('No older versions yet'), findsOneWidget);
  });
}

/// The two panes of the desktop frame: each is read from top to bottom by
/// itself.
(FrameDigest, FrameDigest) _panes(Brightness brightness) {
  final spec = _spec('page_versions_desktop', brightness);
  final row = (spec['body']! as List).single as Map;
  final panes = row['c'] as List;
  FrameDigest digest(Object? pane) => frameDigest({
    ...spec,
    'top': <Object?>[],
    'body': [pane],
  });
  return (digest(panes.first), digest(panes.last));
}
