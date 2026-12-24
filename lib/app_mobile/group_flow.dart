part of '../app_mobile.dart';

/// Group spaces in the app (GW.1b, docs/sharing.md → Group spaces): start
/// one, send changes or an invite as a `.anthorumsync`, open one someone sent,
/// and settle keep-both copies.
extension _GroupFlow on _HomeScreenState {
  /// Vaults → New group space: a new app-storage vault, you as the first
  /// member.
  Future<void> _newGroupSpace() async {
    final registry = vaultRegistry;
    if (registry == null) return;
    if (dirty && !await _save(syncAfter: false)) return;
    final name = (await _askText('Name of the group space'))?.trim();
    if (name == null || name.isEmpty || !mounted) return;
    final you = (await _askText('Your name, shown to the group'))?.trim();
    if (you == null || you.isEmpty || !mounted) return;
    final entry = await createGroupVault(registry, name: name, you: you);
    if (!mounted) return;
    await registry.select(entry);
    await _openVault(entry);
    if (!mounted) return;
    showSnack(context, 'Started $name. Invite your group from Shares');
  }

  /// Shares in a group space.
  Future<void> _showGroup(GroupSpace space) async {
    final v = vault;
    if (v == null) return;
    final me = await readGroupMe(v.storage);
    final pending = me == null
        ? const <GroupChange>[]
        : await pendingGroupChanges(
            v.storage,
            memberId: me,
            now: DateTime.now(),
          );
    final copies = await groupCopies(v.storage);
    if (!mounted) return;
    await showAppSheet<void>(
      context,
      isScrollControlled: true,
      builder: (context) => GroupSheet(
        space: space,
        me: me,
        pending: pending.length,
        copies: copies,
        onSend: () {
          Navigator.pop(context);
          unawaited(_sendGroupFile(space, invite: false));
        },
        onInvite: () {
          Navigator.pop(context);
          unawaited(_sendGroupFile(space, invite: true));
        },
        onCopy: (copy) {
          Navigator.pop(context);
          unawaited(_settleGroupCopy(copy));
        },
      ),
    );
  }

  Future<void> _sendGroupFile(GroupSpace space, {required bool invite}) async {
    final v = vault;
    if (v == null) return;
    final me = await readGroupMe(v.storage);
    if (me == null) return;
    try {
      final bundle = invite
          ? await buildGroupInvite(v.storage, memberId: me, now: DateTime.now())
          : await buildGroupBundle(
              v.storage,
              memberId: me,
              now: DateTime.now(),
            );
      if (!mounted) return;
      await _shareFileBytes(
        invite ? '${space.name} invite' : '${space.name} changes',
        bundle.zip,
        extension: 'anthorumsync',
        mimeType: 'application/octet-stream',
      );
    } on StateError catch (error) {
      if (mounted) showSnack(context, error.message);
    }
  }

  Future<void> _settleGroupCopy(GroupCopy copy) async {
    final v = vault;
    if (v == null) return;
    final takeTheirs = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(copy.of.split('/').last),
        content: const Text(
          'Both of you changed this file. Keep your version, or take theirs?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep mine'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Take theirs'),
          ),
        ],
      ),
    );
    if (takeTheirs == null || !mounted || vault != v) return;
    await resolveGroupCopy(v.storage, copy.copy, takeTheirs: takeTheirs);
    if (!mounted) return;
    unawaited(workspace.refreshIndex(always: true));
  }

  /// A `.anthorumsync` from Open shared file (or the OS): into its space, or
  /// a new space from an invite.
  Future<void> _openGroupBytes(
    VaultRegistry registry,
    Uint8List bytes,
    ({String space, String name, String from, bool invite}) peek,
  ) async {
    try {
      final opened = await openGroupBundle(
        registry,
        bytes,
        peek: peek,
        askName: () => _askText('Your name, shown to the group'),
      );
      if (!mounted) return;
      if (registry.activeId != opened.entry.id) {
        await registry.select(opened.entry);
        await _openVault(opened.entry);
      } else {
        await workspace.refreshIndex(always: true);
      }
      if (!mounted) return;
      final result = opened.result;
      showSnack(
        context,
        opened.joined
            ? 'Joined ${peek.name}. Send changes to say hello'
            : result == null
            ? 'Opened ${peek.name}'
            : [
                '${result.applied.length} '
                    '${result.applied.length == 1 ? 'change' : 'changes'} '
                    'from ${peek.from}',
                if (result.kept.isNotEmpty) '${result.kept.length} kept both',
              ].join(' · '),
      );
    } on StateError catch (error) {
      if (mounted) showSnack(context, error.message);
    } on FormatException catch (error) {
      if (mounted) showSnack(context, 'Not a group file: ${error.message}');
    }
  }
}
