import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/github/github_client.dart';
import 'package:anthorum/github/github_projects.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/github_project_board.dart';
import 'package:anthorum_core/anthorum_core.dart';

class FakeGraphQL extends GitHubClient {
  final calls = <Map<String, dynamic>>[];
  bool fail = false;
  bool failLoad = false;
  String viewer = 'a';
  bool canUpdate = false;
  int? itemCount;
  @override
  Future<Map<String, dynamic>> graphQL(
    String query,
    Map<String, dynamic> variables,
  ) async {
    calls.add({'query': query, ...variables});
    if (failLoad && !query.contains('mutation')) {
      throw StateError('offline');
    }
    if (query.contains('mutation')) {
      if (fail) throw StateError('offline');
      return {};
    }
    final second = variables['after'] != null;
    return {
      'viewer': {'login': viewer},
      'repositoryOwner': {
        'projectV2': {
          'id': 'project',
          'viewerCanUpdate': canUpdate,
          'fields': {
            'nodes': [
              {
                '__typename': 'ProjectV2SingleSelectField',
                'id': 'field',
                'name': 'Status',
                'options': [
                  {'id': 'todo', 'name': 'Todo'},
                  {'id': 'done', 'name': 'Done'},
                ],
              },
            ],
          },
          'items': {
            'nodes': itemCount != null
                ? [
                    for (var i = 0; i < itemCount!; i++)
                      {
                        'id': 'item-$i',
                        'fieldValues': {
                          'nodes': [
                            {
                              'optionId': 'todo',
                              'field': {'id': 'field'},
                            },
                          ],
                        },
                        'content': {'title': 'Card $i'},
                      },
                  ]
                : [
                    {
                      'id': second ? 'two' : 'one',
                      'fieldValues': {
                        'nodes': [
                          {
                            'optionId': 'todo',
                            'field': {'id': 'field'},
                          },
                        ],
                      },
                      'content': {
                        'title': second ? 'Second' : 'First',
                        'number': 1,
                        'repository': {'nameWithOwner': 'a/b'},
                      },
                    },
                  ],
            'pageInfo': {
              'hasNextPage': itemCount == null && !second,
              'endCursor': second ? null : 'cursor',
            },
          },
        },
      },
    };
  }
}

void main() {
  testWidgets('large project columns build cards as they are scrolled', (
    tester,
  ) async {
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('github-board-lazy'),
    );
    addTearDown(() => dir!.delete(recursive: true));
    await tester.pumpWidget(
      MaterialApp(
        home: GitHubProjectBoard(
          board: const Board(
            id: 'b',
            title: 'Board',
            scopeExtra: {
              'github_project': {'owner': 'a', 'number': 1},
            },
          ),
          storage: Vault(dir!).storage,
          client: () async => FakeGraphQL()..itemCount = 100,
          deviceId: 'test',
        ),
      ),
    );
    await tester.pumpAndSettle();
    final list = tester.widget<ListView>(
      find.descendant(
        of: find.byKey(const ValueKey('project-column-todo')),
        matching: find.byType(ListView),
      ),
    );
    expect(list.childrenDelegate, isA<SliverChildBuilderDelegate>());
    expect(find.text('Card 0'), findsOneWidget);
    expect(find.text('Card 99', skipOffstage: false), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Card 99'),
      500,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('project-column-todo')),
        matching: find.byType(Scrollable),
      ),
    );
    expect(find.text('Card 99'), findsOneWidget);
  });
  testWidgets('empty GitHub columns explain their state', (tester) async {
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('github-board-empty'),
    );
    addTearDown(() => dir!.delete(recursive: true));
    await tester.pumpWidget(
      MaterialApp(
        home: GitHubProjectBoard(
          board: const Board(
            id: 'b',
            title: 'Board',
            scopeExtra: {
              'github_project': {'owner': 'a', 'number': 1},
            },
          ),
          storage: Vault(dir!).storage,
          client: () async => FakeGraphQL()..itemCount = 0,
          deviceId: 'test',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No cards'), findsAtLeastNWidgets(1));
  });

  testWidgets('project load errors offer retry', (tester) async {
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('github-board-retry'),
    );
    addTearDown(() => dir!.delete(recursive: true));
    final client = FakeGraphQL()..failLoad = true;
    await tester.pumpWidget(
      MaterialApp(
        home: GitHubProjectBoard(
          board: const Board(
            id: 'b',
            title: 'Board',
            scopeExtra: {
              'github_project': {'owner': 'a', 'number': 1},
            },
          ),
          storage: Vault(dir!).storage,
          client: () async => client,
          deviceId: 'test',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Try again'), findsOneWidget);
    client.failLoad = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Todo'), findsOneWidget);
  });
  test('status options, paginated items and mutation', () async {
    final client = FakeGraphQL();
    final projects = GitHubProjects(client);
    final board = await projects.fetchProjectBoardFromGitHub('a', 1);
    expect(board.columns.map((c) => c.name), ['No status', 'Todo', 'Done']);
    expect(board.items.map((i) => i.title), ['First', 'Second']);
    expect(client.calls[1]['after'], 'cursor');
    await projects.setProjectItemStatus(board.id, 'one', board.fieldId, 'done');
    expect(client.calls.last['optionId'], 'done');
    expect(
      client.calls.last['query'],
      contains('updateProjectV2ItemFieldValue'),
    );
  });
  test(
    'project is writable only for its owner or an authorized viewer',
    () async {
      final client = FakeGraphQL()..viewer = 'other';
      final projects = GitHubProjects(client);
      expect(
        (await projects.fetchProjectBoardFromGitHub('a', 1)).canMove,
        false,
      );
      client.canUpdate = true;
      expect(
        (await projects.fetchProjectBoardFromGitHub('a', 1)).canMove,
        true,
      );
      client.canUpdate = false;
      client.viewer = 'A';
      expect(
        (await projects.fetchProjectBoardFromGitHub('a', 1)).canMove,
        true,
      );
    },
  );

  testWidgets('read-only project shows a lock and cannot be dragged', (
    tester,
  ) async {
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('github-board'),
    );
    addTearDown(() => dir!.delete(recursive: true));
    final client = FakeGraphQL()..viewer = 'other';
    await tester.pumpWidget(
      MaterialApp(
        home: GitHubProjectBoard(
          board: const Board(
            id: 'b',
            title: 'Board',
            scopeExtra: {
              'github_project': {'owner': 'a', 'number': 1},
            },
          ),
          storage: Vault(dir!).storage,
          client: () async => client,
          deviceId: 'test',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Read-only'), findsOneWidget);
    expect(find.byType(LongPressDraggable<ProjectItem>), findsNothing);
    expect(
      client.calls.where(
        (call) => (call['query'] as String).contains('mutation'),
      ),
      isEmpty,
    );
  });

  testWidgets('a card moves from its menu, without a drag', (tester) async {
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('github-board'),
    );
    addTearDown(() => dir!.delete(recursive: true));
    final client = FakeGraphQL();
    await tester.pumpWidget(
      MaterialApp(
        home: GitHubProjectBoard(
          board: const Board(
            id: 'b',
            title: 'Board',
            scopeExtra: {
              'github_project': {'owner': 'a', 'number': 1},
            },
          ),
          storage: Vault(dir!).storage,
          client: () async => client,
          deviceId: 'test',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Move First to'));
    await tester.pumpAndSettle();
    expect(find.text('Move to Todo'), findsNothing);
    await tester.tap(find.text('Move to Done'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('project-column-done')),
        matching: find.text('First'),
      ),
      findsOneWidget,
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
  });

  testWidgets('failed move reverts and reports error', (tester) async {
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('github-board'),
    );
    addTearDown(() => dir!.delete(recursive: true));
    final client = FakeGraphQL()..fail = true;
    await tester.pumpWidget(
      MaterialApp(
        home: GitHubProjectBoard(
          board: const Board(
            id: 'b',
            title: 'Board',
            scopeExtra: {
              'github_project': {'owner': 'a', 'number': 1},
            },
          ),
          storage: Vault(dir!).storage,
          client: () async => client,
          deviceId: 'test',
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('First')),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(
      tester.getCenter(find.byKey(const ValueKey('project-column-done'))),
    );
    await tester.pump();
    await gesture.up();
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    expect(find.textContaining('Could not move the card'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('project-column-todo')),
        matching: find.text('First'),
      ),
      findsOneWidget,
    );
    expect(client.calls.last['optionId'], 'done');
  });
}
