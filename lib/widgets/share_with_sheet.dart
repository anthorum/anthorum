// Surface: shares
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import '../group_spaces.dart';
import '../vault_registry.dart';

/// "Share with someone", the one door to sharing: a shared vault goes straight
/// to its Share page; otherwise the person first chooses what to share, also in
/// a vault of their own that another device has.
///
/// [showSharePage] shows the Share page of the open vault, [newSharedVault]
/// starts a shared vault and opens it, [addPerson] makes the open vault a
/// shared one after asking, and shows its Share page.
Future<void> openShareWithSomeone(
  BuildContext context, {
  required VaultRegistry registry,
  required Future<void> Function() showSharePage,
  required Future<void> Function(VaultEntry entry) switchVault,
  required Future<void> Function() newSharedVault,
  required Future<void> Function() addPerson,
}) async {
  final open = registry.active;
  final groups = await groupSpaces(registry.entries);
  bool shared(VaultEntry entry) =>
      groups.containsKey(entry.id) || entry.peers.isNotEmpty;
  if (groups.containsKey(open.id)) return showSharePage();
  if (!context.mounted) return;
  final choice = await showAppSheet<Object>(
    context,
    isScrollControlled: true,
    builder: (context) => ShareWithSheet(
      open: open.name,
      // A vault someone shared to be read can not be shared on from here.
      readOnly: open.shareSource != null,
      others: [
        for (final entry in registry.entries)
          if (entry.id != open.id && shared(entry)) entry,
      ],
    ),
  );
  if (choice == null || !context.mounted) return;
  if (choice is VaultEntry) {
    await switchVault(choice);
    if (registry.activeId == choice.id) await showSharePage();
  } else if (choice == ShareWith.newVault) {
    await newSharedVault();
    // Cancelled at a name: nothing to share.
    if (registry.activeId != open.id) await showSharePage();
  } else if (choice == ShareWith.addPerson) {
    await addPerson();
  } else {
    await showSharePage();
  }
}

/// What the person picked besides another shared vault.
enum ShareWith { newVault, addPerson, theirCode }

// Frame: share_with_sheet
/// The choice of what to share. Pops a [ShareWith] or a [VaultEntry].
class ShareWithSheet extends StatelessWidget {
  const ShareWithSheet({
    super.key,
    required this.open,
    this.others = const [],
    this.readOnly = false,
  });

  /// The name of the open vault.
  final String open;

  /// Vaults that are shared already.
  final List<VaultEntry> others;
  final bool readOnly;

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'Share with someone',
    subtitle: 'What do you want to share?',
    children: [
      for (final entry in others)
        AppTile(
          icon: Icons.group_outlined,
          title: entry.name,
          subtitle: 'Shared already',
          onTap: () => Navigator.pop(context, entry),
        ),
      AppTile(
        icon: Icons.group_add_outlined,
        title: 'A new shared box',
        subtitle: 'For a trip or a family. Only what you put there is shared',
        onTap: () => Navigator.pop(context, ShareWith.newVault),
      ),
      if (!readOnly) ...[
        AppTile(
          icon: Icons.person_add_alt,
          title: 'Add a person to $open',
          subtitle: 'They get all its pages. It stays the same box',
          onTap: () => Navigator.pop(context, ShareWith.addPerson),
        ),
        AppTile(
          icon: Icons.qr_code_scanner,
          title: 'I have their code',
          subtitle: 'Scan or type it to join what they share',
          onTap: () => Navigator.pop(context, ShareWith.theirCode),
        ),
      ],
    ],
  );
}
