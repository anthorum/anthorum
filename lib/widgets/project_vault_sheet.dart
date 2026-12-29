// Feature: vaults
// Surface: entityOwnVault
import 'package:anthorum_core/project_vault.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:material_ui/material_ui.dart';

/// What the person chose: the [paths] of pages and boards that go.
typedef ProjectMove = ({String name, Set<String> paths, bool keep, bool offer});

/// Over a page that lives in a project's own vault, or stands for it.
class OwnVaultLine extends StatelessWidget {
  const OwnVaultLine({super.key, required this.name, required this.onOpen});

  final String name;

  /// Null when the vault is not on this device.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: kSpace16, right: kSpace8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            onOpen == null
                ? 'In its own vault, $name. It is not on this device.'
                : 'In its own vault, $name',
            style: Theme.of(context).textTheme.labelMedium,
          ),
        ),
        if (onOpen != null)
          // Surface: entityOwnVault
          TextButton(
            key: const Key('open-own-vault'),
            onPressed: onOpen,
            child: const Text('Open vault'),
          ),
      ],
    ),
  );
}

// Frame: project_vault_sheet
/// The list a person confirms before a project gets a vault of its own. Pops
/// with a [ProjectMove].
class ProjectVaultSheet extends StatefulWidget {
  const ProjectVaultSheet({
    super.key,
    required this.choice,
    this.devices = const [],
    this.nextcloud = false,
  });

  final ProjectChoice choice;

  /// The person's other devices that sync the vault it leaves.
  final List<String> devices;

  /// The vault it leaves is on Nextcloud; the new one is not yet.
  final bool nextcloud;

  @override
  State<ProjectVaultSheet> createState() => _ProjectVaultSheetState();
}

class _ProjectVaultSheetState extends State<ProjectVaultSheet> {
  /// Rows shown before "Show all".
  static const _few = 6;

  late final _name = TextEditingController(text: widget.choice.project.title);
  late final Set<String> _paths = widget.choice.chosen;
  var _keep = false;
  var _offer = true;
  final _open = <String>{};

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  static String _count(int n, String one) => '$n $one${n == 1 ? '' : 's'}';

  List<Widget> _group(
    BuildContext context,
    String title,
    List<ProjectPart> all,
  ) {
    if (all.isEmpty) return const [];
    final shown = _open.contains(title) || all.length <= _few + 1
        ? all
        : all.take(_few).toList();
    return [
      const SizedBox(height: kSpace16),
      Text(title, style: Theme.of(context).textTheme.titleSmall),
      for (final part in shown)
        CheckboxListTile(
          key: ValueKey('part-${part.path}'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(
            part.title,
            // The project's own row can't be unticked, yet it does go.
            style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
          ),
          subtitle: part.why.isEmpty ? null : Text(part.why),
          value: _paths.contains(part.path),
          // The project itself always goes.
          onChanged: part.path == widget.choice.project.path
              ? null
              : (on) => setState(
                  () => on! ? _paths.add(part.path) : _paths.remove(part.path),
                ),
        ),
      if (shown.length < all.length)
        TextButton(
          onPressed: () => setState(() => _open.add(title)),
          child: Text('Show all ${all.length}'),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final choice = widget.choice;
    final files = choice.filesOf(_paths).length;
    final pages = choice.pages.where((p) => _paths.contains(p.path)).length;
    final small = Theme.of(context).textTheme.bodyMedium;
    return AppSheet(
      title: 'Move to its own vault',
      subtitle:
          'You open that vault to work on it. A page here keeps the links to '
          'it working, and you can put it back.',
      children: [
        TextField(
          key: const Key('project-vault-name'),
          controller: _name,
          decoration: const InputDecoration(
            labelText: 'Name of the vault',
            border: kFieldBorder,
          ),
          onChanged: (_) => setState(() {}),
        ),
        ..._group(context, 'Goes with it', [
          for (final part in choice.parts)
            if (part.goes) part,
        ]),
        ..._group(context, 'Tick what should go too', [
          for (final part in choice.parts)
            if (!part.goes) part,
        ]),
        const SizedBox(height: kSpace8),
        if (files > 0)
          Text(
            files == 1
                ? 'The picture or file on them goes too.'
                : 'The $files pictures and files on them go too.',
            style: small,
          ),
        if (choice.stayingTasks > 0)
          Text(
            '${_count(choice.stayingTasks, 'task')} on pages that stay, such '
            'as your journal, ${choice.stayingTasks == 1 ? 'stays' : 'stay'} '
            'there.',
            style: small,
          ),
        if (widget.nextcloud)
          Text(
            'The new vault is not on Nextcloud until you connect it there.',
            style: small,
          ),
        SwitchListTile(
          key: const Key('project-vault-keep'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Keep the original here too'),
          subtitle: const Text('Then a change in one does not reach the other'),
          value: _keep,
          onChanged: (on) => setState(() => _keep = on),
        ),
        if (widget.devices.isNotEmpty)
          SwitchListTile(
            key: const Key('project-vault-offer'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Offer it to my other devices'),
            subtitle: Text(widget.devices.join(', ')),
            value: _offer,
            onChanged: (on) => setState(() => _offer = on),
          ),
        const SizedBox(height: kSpace16),
        FilledButton(
          key: const Key('project-vault-go'),
          onPressed: _name.text.trim().isEmpty
              ? null
              : () => Navigator.pop(context, (
                  name: _name.text.trim(),
                  paths: {..._paths},
                  keep: _keep,
                  offer: _offer && widget.devices.isNotEmpty,
                )),
          child: Text('${_keep ? 'Copy' : 'Move'} ${_count(pages, 'page')}'),
        ),
      ],
    );
  }
}
