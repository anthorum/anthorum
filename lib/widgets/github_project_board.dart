// Surface: boardGitHub
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_ui/github_client.dart';
import '../github/github_projects.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/ds/kanban.dart';
import 'package:anthorum_ui/ds/load_view.dart';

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
              child: KanbanBoard(
                columns: [
                  for (final column in board.columns)
                    _column(
                      board,
                      column,
                      itemsByStatus[column.id] ?? const [],
                    ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );

  KanbanColumn _column(
    ProjectBoard board,
    ProjectColumn column,
    List<ProjectItem> items,
  ) => KanbanColumn(
    id: column.id ?? '',
    title: column.name,
    count: items.length,
    hint: items.isEmpty ? const Text('No cards') : null,
    itemCount: items.length,
    canDrop: (_) => !busy,
    onDrop: board.canMove
        ? (item, _) => move(board, item as ProjectItem, column)
        : null,
    item: (_, i) => KanbanCard(
      data: board.canMove ? items[i] : null,
      child: ListTile(
        title: Text(items[i].title),
        subtitle: Text(
          [
            if (items[i].number != null) '#${items[i].number}',
            ?items[i].repo,
          ].join(' · '),
        ),
        trailing: board.canMove ? _moveMenu(board, items[i]) : null,
      ),
    ),
  );
}
