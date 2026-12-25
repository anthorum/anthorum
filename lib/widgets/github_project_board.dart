import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';
import '../github/github_client.dart';
import '../github/github_projects.dart';
import 'constants.dart';
import 'snack.dart';
import 'ds/load_view.dart';

class GitHubProjectBoard extends StatefulWidget {
  const GitHubProjectBoard({
    super.key,
    required this.board,
    required this.storage,
    required this.client,
    required this.deviceId,
  });
  final Board board;
  final VaultStorage storage;
  final Future<GitHubClient> Function() client;
  final String deviceId;
  @override
  State<GitHubProjectBoard> createState() => _GitHubProjectBoardState();
}

class _GitHubProjectBoardState extends State<GitHubProjectBoard> {
  /// Goes up to load the project again.
  int loads = 0;
  bool busy = false;
  void reload() => setState(() => loads++);

  Future<ProjectBoard> load() async {
    final scope = widget.board.scopeExtra['github_project'] as Map;
    return GitHubProjects(await widget.client()).fetchProjectBoardFromGitHub(
      scope['owner'] as String,
      scope['number'] as int,
    );
  }

  Future<void> move(
    ProjectBoard board,
    ProjectItem item,
    ProjectColumn column,
  ) async {
    if (!board.canMove || busy || item.status == column.id) return;
    final previous = item.status;
    setState(() {
      busy = true;
      item.status = column.id;
    });
    var moved = false;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await GitHubProjects(
        await widget.client(),
      ).setProjectItemStatus(board.id, item.id, board.fieldId, column.id);
      moved = true;
      await appendDecisions(widget.storage, 'github', [
        Decision(
          at: DateTime.now().toIso8601String(),
          device: widget.deviceId,
          item: item.id,
          source: 'github_project',
          action: 'status',
          target: column.name,
        ),
      ]);
    } catch (error, stack) {
      if (mounted && !moved) setState(() => item.status = previous);
      showError(
        messenger,
        moved ? 'note the move in this vault' : 'move the card',
        error,
        stack: stack,
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// The way to move a card without dragging it.
  Widget _moveMenu(ProjectBoard board, ProjectItem item) =>
      PopupMenuButton<ProjectColumn>(
        key: ValueKey('project-move-${item.id}'),
        tooltip: 'Move ${item.title} to',
        enabled: !busy,
        onSelected: (column) => move(board, item, column),
        itemBuilder: (_) => [
          for (final column in board.columns)
            if (column.id != item.status)
              PopupMenuItem(
                value: column,
                child: Text('Move to ${column.name}'),
              ),
        ],
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.board.title),
      actions: [
        IconButton(
          onPressed: busy ? null : reload,
          icon: const Icon(Icons.refresh),
          tooltip: 'Refresh',
        ),
      ],
    ),
    body: LoadView<ProjectBoard>(
      load: load,
      doing: 'load the project',
      reloadOn: loads,
      builder: (context, board) {
        final itemsByStatus = <String?, List<ProjectItem>>{};
        for (final item in board.items) {
          (itemsByStatus[item.status] ??= []).add(item);
        }
        return Column(
          children: [
            if (!board.canMove)
              const ListTile(
                leading: Icon(Icons.lock),
                title: Text('Read-only: no permission to move cards'),
              ),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final column in board.columns)
                      SizedBox(
                        width: 260,
                        child: Padding(
                          padding: const EdgeInsets.all(kSpace8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                column.name,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              Expanded(
                                child: DragTarget<ProjectItem>(
                                  onWillAcceptWithDetails: (_) =>
                                      board.canMove && !busy,
                                  onAcceptWithDetails: (details) =>
                                      move(board, details.data, column),
                                  builder: (context, candidates, rejected) =>
                                      Container(
                                        key: ValueKey(
                                          'project-column-${column.id}',
                                        ),
                                        color: candidates.isEmpty
                                            ? null
                                            : Theme.of(
                                                context,
                                              ).colorScheme.primaryContainer,
                                        child:
                                            (itemsByStatus[column.id]
                                                    ?.isEmpty ??
                                                true)
                                            ? const Padding(
                                                padding: EdgeInsets.all(
                                                  kSpace16,
                                                ),
                                                child: Text('No cards'),
                                              )
                                            : ListView.builder(
                                                itemCount:
                                                    itemsByStatus[column.id]!
                                                        .length,
                                                itemBuilder: (context, index) {
                                                  final item =
                                                      itemsByStatus[column
                                                          .id]![index];
                                                  final card = Card(
                                                    child: ListTile(
                                                      title: Text(item.title),
                                                      subtitle: Text(
                                                        [
                                                          if (item.number !=
                                                              null)
                                                            '#${item.number}',
                                                          if (item.repo != null)
                                                            item.repo!,
                                                        ].join(' · '),
                                                      ),
                                                      trailing: board.canMove
                                                          ? _moveMenu(
                                                              board,
                                                              item,
                                                            )
                                                          : null,
                                                    ),
                                                  );
                                                  if (!board.canMove) {
                                                    return card;
                                                  }
                                                  return LongPressDraggable<
                                                    ProjectItem
                                                  >(
                                                    data: item,
                                                    feedback: Material(
                                                      child: SizedBox(
                                                        width: 240,
                                                        child: ListTile(
                                                          title: Text(
                                                            item.title,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                    childWhenDragging:
                                                        const SizedBox(
                                                          height: 48,
                                                        ),
                                                    child: card,
                                                  );
                                                },
                                              ),
                                      ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}
