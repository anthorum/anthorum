import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/ai/ai_settings.dart';
import 'package:anthorum/audio/processing_policy.dart';
import 'package:anthorum/widgets/ai_priority_settings.dart';
import 'package:anthorum/widgets/ai_processing_settings.dart';

const studio = AiConnection(
  id: 'studio',
  label: 'Studio',
  url: 'http://studio/v1',
);
const chatgpt = AiConnection(
  id: 'chatgpt',
  label: 'ChatGPT',
  kind: 'codex-cli',
  cloud: true,
);
const claude = AiConnection(
  id: 'claude',
  label: 'Claude',
  kind: 'claude-cli',
  cloud: true,
);

const connections = [studio, chatgpt, claude];

Future<void> pumpPriority(
  WidgetTester tester,
  AiSettings settings, {
  required ValueChanged<AiSettings> onChanged,
}) async {
  var current = settings;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => SingleChildScrollView(
            child: AiPrioritySection(
              settings: current,
              onChanged: (next) {
                setState(() => current = next);
                onChanged(next);
              },
            ),
          ),
        ),
      ),
    ),
  );
}

Finder orderButton(String task, String direction, String id) =>
    find.byKey(ValueKey('priority-$task-$direction-$id'));

void main() {
  testWidgets('a mode switched off elsewhere is not switched on again', (
    tester,
  ) async {
    final written = <AiSettings>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AiProcessingSettings(
              section: AiSettingsSection.screenshots,
              read: () async => const AudioPolicy(),
              write: (_) async {},
              processNow: () async {},
              readAi: () async => const AiSettings(
                connections: connections,
                screenshots: AiServerTask(connection: 'studio', mode: 'watch'),
              ),
              writeAi: (next) async => written.add(next),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Studio').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('ChatGPT').last);
    await tester.pumpAndSettle();
    if (find.text('Allow').evaluate().isNotEmpty) {
      await tester.tap(find.text('Allow'));
      await tester.pumpAndSettle();
    }
    expect(written.last.screenshots.connection, 'chatgpt');
    // Null: the file keeps the mode it has.
    expect(written.last.screenshots.mode, isNull);
  });

  testWidgets('shows the three task blocks and each ordered connection', (
    tester,
  ) async {
    await pumpPriority(
      tester,
      const AiSettings(
        connections: connections,
        priority: {
          'translate': ['studio', 'chatgpt'],
          'enrich': ['claude'],
          'phrases': ['studio'],
          'transcribe': ['claude'],
        },
      ),
      onChanged: (_) {},
    );

    expect(find.text('Connection order'), findsOneWidget);
    expect(find.text('Translation'), findsOneWidget);
    expect(find.text('Links'), findsOneWidget);
    expect(find.text('Phrases'), findsOneWidget);
    expect(find.text('Transcription'), findsNothing);
    expect(find.text('1'), findsNWidgets(3));
    expect(find.text('2'), findsOneWidget);
    expect(find.text('Studio'), findsNWidgets(2));
    expect(find.text('ChatGPT'), findsOneWidget);
    expect(find.text('Claude'), findsOneWidget);
    expect(find.text('Sends your text off-device'), findsNWidgets(2));
    expect(
      find.text(
        'Page text leaves this device when an earlier connection fails',
      ),
      findsNWidgets(2),
    );
  });

  testWidgets('shows missing ids, label fallback, and cloud notice per block', (
    tester,
  ) async {
    await pumpPriority(
      tester,
      const AiSettings(
        connections: [
          AiConnection(id: 'blank', label: ''),
          chatgpt,
        ],
        priority: {
          'translate': ['gone', 'chatgpt'],
          'enrich': ['blank'],
        },
      ),
      onChanged: (_) {},
    );

    expect(find.text('gone'), findsOneWidget);
    expect(find.text('Not configured'), findsOneWidget);
    expect(find.text('blank'), findsOneWidget);
    expect(
      find.text(
        'Page text leaves this device when an earlier connection fails',
      ),
      findsOneWidget,
    );
    expect(find.text('Sends your text off-device'), findsOneWidget);
  });

  testWidgets('moves a connection while preserving other task priorities', (
    tester,
  ) async {
    AiSettings? changed;
    const initial = AiSettings(
      connections: connections,
      priority: {
        'translate': ['studio', 'chatgpt'],
        'enrich': ['claude'],
        'phrases': ['studio', 'claude'],
      },
    );
    await pumpPriority(tester, initial, onChanged: (next) => changed = next);

    expect(
      tester
          .widget<IconButton>(orderButton('translate', 'up', 'studio'))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(orderButton('translate', 'down', 'chatgpt'))
          .onPressed,
      isNull,
    );
    expect(
      tester.getSize(orderButton('translate', 'down', 'studio')).width,
      greaterThanOrEqualTo(48),
    );
    expect(
      tester.getSize(orderButton('translate', 'down', 'studio')).height,
      greaterThanOrEqualTo(48),
    );
    await tester.tap(orderButton('translate', 'down', 'studio'));

    expect(changed!.priorityFor('translate'), ['chatgpt', 'studio']);
    expect(changed!.priorityFor('enrich'), ['claude']);
    expect(changed!.priorityFor('phrases'), ['studio', 'claude']);
  });

  testWidgets('remove clears ids and add menu appends available connections', (
    tester,
  ) async {
    AiSettings? changed;
    await pumpPriority(
      tester,
      const AiSettings(
        connections: connections,
        priority: {
          'translate': ['studio', 'chatgpt'],
        },
      ),
      onChanged: (next) => changed = next,
    );

    await tester.tap(
      find.byKey(const ValueKey('priority-translate-remove-studio')),
    );
    await tester.pump();
    expect(changed!.priorityFor('translate'), ['chatgpt']);
    await tester.tap(
      find.byKey(const ValueKey('priority-translate-remove-chatgpt')),
    );
    await tester.pump();
    expect(changed!.priorityFor('translate'), isEmpty);
    expect(
      find.text('Not set: the task uses its own server'),
      findsNWidgets(3),
    );
    expect(find.byTooltip('Add connection'), findsNWidgets(3));

    await tester.tap(find.byKey(const ValueKey('priority-translate-add')));
    await tester.pumpAndSettle();
    expect(find.text('Studio'), findsOneWidget);
    expect(find.text('ChatGPT'), findsOneWidget);
    expect(find.text('Claude'), findsOneWidget);
    await tester.tap(find.text('Claude').last);
    await tester.pumpAndSettle();
    expect(changed!.priorityFor('translate'), ['claude']);
  });

  testWidgets('add menu lists unlisted connections in settings order', (
    tester,
  ) async {
    AiSettings? changed;
    await pumpPriority(
      tester,
      const AiSettings(
        connections: connections,
        priority: {
          'translate': ['chatgpt'],
        },
      ),
      onChanged: (next) => changed = next,
    );
    await tester.tap(find.byKey(const ValueKey('priority-translate-add')));
    await tester.pumpAndSettle();
    final items = find.descendant(
      of: find.byType(PopupMenuItem<String>),
      matching: find.byType(Text),
    );
    expect(
      [for (final t in tester.widgetList<Text>(items)) t.data],
      ['Studio', 'Claude'],
    );
    await tester.tap(find.widgetWithText(PopupMenuItem<String>, 'Studio'));
    await tester.pumpAndSettle();
    expect(changed!.priorityFor('translate'), ['chatgpt', 'studio']);
  });

  testWidgets('no add button when every connection is listed', (tester) async {
    await pumpPriority(
      tester,
      const AiSettings(
        connections: [studio, chatgpt],
        priority: {
          'translate': ['studio', 'chatgpt'],
        },
      ),
      onChanged: (_) {},
    );
    expect(find.byKey(const ValueKey('priority-translate-add')), findsNothing);
    expect(find.byTooltip('Add connection'), findsNWidgets(2));
  });

  testWidgets(
    'servers section shows priority only with configured connections',
    (tester) async {
      AiSettings current = const AiSettings(
        connections: connections,
        priority: {
          'translate': ['studio', 'chatgpt'],
        },
      );
      AiSettings? saved;
      Future<void> pumpServers() async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: AiProcessingSettings(
                  section: AiSettingsSection.servers,
                  read: () async => const AudioPolicy(),
                  write: (_) async {},
                  processNow: () async {},
                  readAi: () async => current,
                  writeAi: (next) async {
                    current = next;
                    saved = next;
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await pumpServers();
      expect(find.byType(AiPrioritySection), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Add server')).dy,
        lessThan(tester.getTopLeft(find.text('Connection order')).dy),
      );
      await tester.tap(orderButton('translate', 'down', 'studio'));
      await tester.pump();
      expect(saved!.priorityFor('translate'), ['chatgpt', 'studio']);

      current = const AiSettings();
      await tester.pumpWidget(const SizedBox());
      await pumpServers();
      expect(find.byType(AiPrioritySection), findsNothing);
    },
  );

  testWidgets('two changes made before the first is written both stay', (
    tester,
  ) async {
    var file = const AiSettings(
      connections: connections,
      priority: {
        'translate': ['studio', 'chatgpt'],
        'enrich': ['studio', 'chatgpt'],
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AiProcessingSettings(
              section: AiSettingsSection.servers,
              read: () async => const AudioPolicy(),
              write: (_) async {},
              processNow: () async {},
              readAi: () async => file,
              writeAi: (next) async {
                await Future<void>.delayed(const Duration(milliseconds: 100));
                file = next;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final task in ['translate', 'enrich']) {
      final button = orderButton(task, 'down', 'studio');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump(const Duration(milliseconds: 10));
    }
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(file.priorityFor('translate'), ['chatgpt', 'studio']);
    expect(file.priorityFor('enrich'), ['chatgpt', 'studio']);
  });

  testWidgets('fits a narrow screen without overflow', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpPriority(
      tester,
      const AiSettings(
        connections: connections,
        priority: {
          'translate': ['studio', 'chatgpt', 'claude'],
        },
      ),
      onChanged: (_) {},
    );
    expect(tester.takeException(), isNull);
  });
}
