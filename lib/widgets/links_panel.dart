import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart' show LinkStatus;

import 'app_icons.dart';
import '../models.dart';
import '../scanner.dart';
import 'constants.dart';

class LinksPanel extends StatelessWidget {
  const LinksPanel({
    super.key,
    required this.current,
    required this.outgoing,
    required this.backlinks,
    required this.fileRefs,
    required this.index,
    required this.resolveLink,
    required this.onOpenLink,
    required this.onOpenPath,
    required this.onOpenFile,
    required this.onEditMetadata,
    this.statusOf,
    this.onUndoLink,
    this.dayItems = const [],
  });

  final String? current;
  final List<String> outgoing;
  final List<String> backlinks;
  final List<String> fileRefs;
  final List<CalendarItem> dayItems;
  final VaultIndex? index;
  final LinkResolution Function(String title) resolveLink;
  final ValueChanged<String> onOpenLink;
  final ValueChanged<String> onOpenPath;
  final ValueChanged<String> onOpenFile;
  final VoidCallback onEditMetadata;

  /// Who made [link]; null shows no badge.
  final LinkStatus? Function(String link)? statusOf;

  /// Called with the link text when the user taps Undo on a machine link.
  final ValueChanged<String>? onUndoLink;

  Widget _trailing(BuildContext context, String link, IconData icon) {
    final status = statusOf?.call(link);
    final label = switch (status) {
      LinkStatus.machine => 'Auto',
      LinkStatus.user => 'You',
      LinkStatus.outdated => 'Outdated',
      _ => null,
    };
    if (label == null) return Icon(icon);
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          key: Key('link-badge-$link'),
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (status == LinkStatus.machine && onUndoLink != null)
          IconButton(
            key: Key('link-undo-$link'),
            tooltip: 'Undo link',
            icon: const Icon(Icons.undo),
            onPressed: () => onUndoLink!(link),
          ),
        Icon(icon),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    child: ListView(
      padding: const EdgeInsets.all(kSpace12),
      children: [
        Text('Context', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: kSpace8),
        Text(current ?? '-', maxLines: 2, overflow: TextOverflow.ellipsis),
        TextButton.icon(
          onPressed: current == null ? null : onEditMetadata,
          icon: const Icon(Icons.tune),
          label: const Text('Edit metadata'),
        ),
        const Divider(height: 28),
        _SectionTitle('Outgoing'),
        if (outgoing.isEmpty) const _EmptyHint('No links from this page yet.'),
        for (final link in outgoing)
          Builder(
            builder: (context) {
              final resolved = resolveLink(link);
              final icon = switch (resolved.status) {
                LinkResolutionStatus.resolved => Icons.open_in_new,
                LinkResolutionStatus.ambiguous => Icons.error_outline,
                LinkResolutionStatus.unresolved => Icons.add,
              };
              final subtitle = switch (resolved.status) {
                LinkResolutionStatus.resolved => resolved.path!,
                LinkResolutionStatus.ambiguous => 'Ambiguous target',
                LinkResolutionStatus.unresolved => 'Unresolved',
              };
              return ListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: kSpace8),
                title: Text(link),
                subtitle: Text(subtitle),
                trailing: _trailing(context, link, icon),
                shape: RoundedRectangleBorder(borderRadius: kRadiusListTile),
                onTap: resolved.status == LinkResolutionStatus.ambiguous
                    ? null
                    : () => onOpenLink(link),
              );
            },
          ),
        const Divider(height: 28),
        _SectionTitle('Linked files'),
        if (fileRefs.isEmpty) const _EmptyHint('No linked files on this note.'),
        for (final path in fileRefs)
          ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: kSpace8),
            leading: const Icon(Icons.attach_file),
            title: Text(path.split('/').last),
            subtitle: Text(path),
            shape: RoundedRectangleBorder(borderRadius: kRadiusListTile),
            onTap: () => onOpenFile(path),
          ),
        if (dayItems.isNotEmpty) ...[
          const Divider(height: 28),
          _SectionTitle('On this day'),
          for (final item in dayItems)
            ListTile(
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: kSpace8),
              leading: Icon(
                item.kind == CalendarItemKind.task
                    ? Icons.task_alt
                    : AppIcons.calendarEvent,
              ),
              title: Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                item.notePath,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              shape: RoundedRectangleBorder(borderRadius: kRadiusListTile),
              onTap: () => onOpenPath(item.notePath),
            ),
        ],
        const Divider(height: 28),
        _SectionTitle('Backlinks'),
        if (backlinks.isEmpty)
          const _EmptyHint('Mention this page elsewhere and it appears here.'),
        for (final path in backlinks)
          ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: kSpace8),
            leading: const Icon(AppIcons.link),
            title: Text(
              index?.notesByPath[path]?.title ?? path,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(path, maxLines: 1, overflow: TextOverflow.ellipsis),
            shape: RoundedRectangleBorder(borderRadius: kRadiusListTile),
            onTap: () => onOpenPath(path),
          ),
      ],
    ),
  );
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: Theme.of(context).textTheme.labelLarge);
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: kSpace8),
    child: Text(text, style: Theme.of(context).textTheme.bodySmall),
  );
}
