// frame: note_habits
//
// A note with a ```habits block: the note's repeating tasks as a tick for
// today and a year of days. With RENDER_DIR set it also saves PNGs.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:anthorum/rich_editor.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/habit_chart.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// Made-up history: [streak] days up to yesterday, then a day missed every
/// [gap] days, back to [from] days ago.
String _task(
  String id,
  String text,
  int gap, {
  required int streak,
  int from = 370,
}) {
  final today = habitDay(DateTime.now());
  final days = [
    for (var i = from; i > 0; i--)
      if (i <= streak || (i - streak - 1) % gap != 0)
        '"${today.subtract(Duration(days: i)).toIso8601String().substring(0, 10)}"',
  ];
  return '#anthorum.task(id: "$id", text: "$text", '
      'recurrence: "RRULE:FREQ=DAILY", completed: (${days.join(', ')},),)';
}

final _source =
    '= Habits\n\n'
    '${_task('read', 'Read ten pages', 9, streak: 12)}\n\n'
    '${_task('walk', 'Walk outside', 3, streak: 4, from: 200)}\n\n'
    '```habits\n```\n\n'
    'Tick the box each evening.\n';

void main() {
  final renderDir = Platform.environment['RENDER_DIR'];
  final shot = GlobalKey();

  setUpAll(() async {
    if (renderDir == null) return;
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

  Future<({AnthorumEditingController controller, List<String> saved})> pump(
    WidgetTester tester, {
    String? source,
    Brightness brightness = Brightness.light,
    double width = 360,
  }) async {
    tester.view.physicalSize = Size(width * 2, 1600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: source ?? _source,
      onSourceChanged: saved.add,
      onError: (e) => fail('$e'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      RepaintBoundary(
        key: shot,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            fontFamily: 'Roboto',
            colorScheme: anthorumColorScheme(brightness),
          ),
          home: Scaffold(
            appBar: AppBar(title: const Text('Habits')),
            body: AnthorumRichEditor(
              controller: controller,
              onInsert: () async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (controller: controller, saved: saved);
  }

  Future<void> render(WidgetTester tester, String name) async {
    if (renderDir == null) return;
    await tester.runAsync(() async {
      final boundary =
          shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$renderDir/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
  }

  HabitYearPainter painter(WidgetTester tester, String id) =>
      tester
              .widget<CustomPaint>(
                find.descendant(
                  of: find.byKey(ValueKey('habit-year-$id')),
                  matching: find.byWidgetPredicate(
                    (w) => w is CustomPaint && w.painter is HabitYearPainter,
                  ),
                ),
              )
              .painter!
          as HabitYearPainter;

  for (final brightness in Brightness.values) {
    testWidgets('note_habits ${brightness.name}', (tester) async {
      await pump(tester, brightness: brightness);
      await render(tester, 'note_habits_${brightness.name}');
      // The year starts on a Monday, so its count depends on the day of the
      // week; the frame was drawn on a Thursday.
      final summary = habitSummary(
        habitsIn(_source).first,
        habitDay(DateTime.now()),
      );
      final frame = File(
        'design/figcraft/specs/note_habits_${brightness.name}.json',
      ).readAsStringSync();
      const drawn = '12 days in a row · 327 in the last year';
      expect(frame, contains(drawn));
      final spec =
          jsonDecode(frame.replaceAll(drawn, summary)) as Map<String, Object?>;
      final page = (spec['body']! as List).single as Map;
      // The note's own text is one editing field and the year is painted, so
      // the frame's habit rows are what can be compared text by text.
      final rows = [
        for (final node in (page['c'] as List).cast<Map>())
          if (node['name'] == 'Habit') (node['c'] as List).first,
      ];
      expect(rows, hasLength(2));
      final result = compareScreen(
        tester,
        frameDigest({...spec, 'top': [], 'body': rows}),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: '$result');
    });
  }

  testWidgets('a wide window keeps the squares small', (tester) async {
    await pump(tester, width: 1000);
    await render(tester, 'note_habits_wide');
    expect(HabitYearPainter.step(2000), kSpace16);
  });

  testWidgets('a tick fills today\'s square and is kept in the note', (
    tester,
  ) async {
    final e = await pump(tester);
    final today = habitDay(DateTime.now());
    final scheme = anthorumColorScheme(Brightness.light);
    expect(
      painter(tester, 'read').colorOf(today),
      scheme.surfaceContainerHighest,
    );

    await tester.tap(find.byKey(const ValueKey('habit-today-read')));
    await tester.pumpAndSettle();
    expect(painter(tester, 'read').colorOf(today), scheme.primary);
    expect(
      painter(tester, 'walk').colorOf(today),
      scheme.surfaceContainerHighest,
    );
    expect(habitsIn(e.saved.last).first.days, contains(today));
    expect(e.saved.last, contains('```habits\n```'));

    await tester.tap(find.byKey(const ValueKey('habit-today-read')));
    await tester.pumpAndSettle();
    expect(habitsIn(e.saved.last).first.days, isNot(contains(today)));
  });

  for (final before in ['- ', '- Evening: ']) {
    testWidgets('a repeating task after "$before" is a habit too', (
      tester,
    ) async {
      const task =
          '#anthorum.task(id: "read", text: "Read", recurrence: "RRULE:FREQ=DAILY")';
      final e = await pump(
        tester,
        source: '- One\n$before$task\n\n```habits\n```\n',
      );
      await tester.tap(find.byKey(const ValueKey('habit-today-read')));
      await tester.pumpAndSettle();
      expect(
        habitsIn(e.saved.last).single.days,
        contains(habitDay(DateTime.now())),
      );
      expect(
        e.saved.last,
        startsWith('- One\n$before#anthorum.task(id: "read"'),
      );
      await tester.tap(find.byKey(const ValueKey('habit-today-read')));
      await tester.pumpAndSettle();
      expect(habitsIn(e.saved.last).single.days, isEmpty);
    });
  }

  testWidgets('a tap on the year ticks another day', (tester) async {
    final e = await pump(
      tester,
      source:
          '#anthorum.task(id: "read", text: "Read", recurrence: "RRULE:FREQ=DAILY")\n\n```habits\n```\n',
    );
    await tester.tap(find.byKey(const ValueKey('habit-year-read')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(habitsIn(e.saved.last).single.days, {habitDay(DateTime.now())});
  });

  testWidgets('a page without repeating tasks says what to do', (tester) async {
    await pump(tester, source: '= Habits\n\n```habits\n```\n');
    expect(find.textContaining('No habits yet'), findsOneWidget);
  });
}
