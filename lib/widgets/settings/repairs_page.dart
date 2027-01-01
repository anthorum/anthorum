// Surface: moreIncoming
import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart'
    show
        HealCheck,
        HealerClaim,
        claimHealer,
        healDeclineLimit,
        healRunLine,
        loadHealChecks,
        readHealerClaim,
        resumeHealCheck;
import 'package:material_ui/material_ui.dart';

import '../../workspace_controller.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/error_text.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import '../heal_cards.dart' show healDetectorLabel;
import 'package:anthorum_ui/ds/snack.dart';
import 'settings_page.dart';

typedef _State = ({
  HealerClaim? healer,
  String? line,
  Map<String, HealCheck> checks,
});

// Frame: settings_repairs
/// Incoming > Did by itself > Repair pages automatically: which device repairs notes by itself, and
/// what the answers so far did to each check (SL.6, SL.7).
class RepairsPage extends StatefulWidget {
  const RepairsPage({
    super.key,
    required this.workspace,
    this.phone,
    this.host,
  });
  final WorkspaceController workspace;

  /// Tests only; null asks the platform.
  final bool? phone;
  final String? host;

  @override
  State<RepairsPage> createState() => _RepairsPageState();
}

class _RepairsPageState extends State<RepairsPage> {
  _State? _state;
  Object? _failed;

  bool get _phone => widget.phone ?? WorkspaceController.isPhoneHealer;
  String? get _me => widget.host ?? widget.workspace.healerHost;
  String get _thisDevice => _phone ? 'this phone' : 'this computer';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final storage = widget.workspace.vault?.storage;
    if (storage == null) return;
    try {
      final state = (
        healer: await readHealerClaim(storage),
        line: await healRunLine(storage),
        checks: await loadHealChecks(storage),
      );
      if (mounted) _show(state, null);
    } on Object catch (error, stack) {
      unawaited(AppLog.instance?.record('repairs page', error, stack));
      if (mounted) _show(null, error);
    }
  }

  void _show(_State? state, Object? failed) => setState(() {
    _state = state;
    _failed = failed;
  });

  Future<void> _change(Future<void> Function() write) async {
    try {
      await write();
    } on Object catch (error, stack) {
      if (mounted) {
        showError(
          ScaffoldMessenger.of(context),
          'save the change',
          error,
          stack: stack,
        );
      }
    }
    await _load();
  }

  Future<void> _claim({bool off = false}) => _change(() async {
    final storage = widget.workspace.vault?.storage;
    final me = _me;
    if (storage == null || me == null) return;
    await claimHealer(
      storage,
      host: me,
      name: widget.workspace.deviceName,
      now: DateTime.now(),
      off: off,
    );
  });

  @override
  Widget build(BuildContext context) {
    final state = _state;
    if (state == null) {
      return SettingsPage(
        title: 'Repairs',
        asList: true,
        children: [
          if (_failed case final failed?)
            AppEmptyState.error(
              title: 'Could not read the repairs',
              hint: errorCause(failed) ?? 'Try again.',
              details: '$failed',
              primaryAction: FilledButton(
                onPressed: () => unawaited(_load()),
                child: const Text('Try again'),
              ),
            ),
        ],
      );
    }
    final healer = state.healer;
    final off = healer?.off ?? false;
    final here = healer != null && !off && healer.host == _me;
    final checks = state.checks.entries.toList()
      ..sort((a, b) {
        // What waits for the owner comes first.
        if (a.value.stopped != b.value.stopped) return a.value.stopped ? -1 : 1;
        return healDetectorLabel(a.key).compareTo(healDetectorLabel(b.key));
      });
    return SettingsPage(
      title: 'Repairs',
      asList: true,
      children: [
        // One switch to a screen reader, with the row's words as its name.
        MergeSemantics(
          child: AppTile(
            key: const Key('repairs-auto'),
            icon: Icons.healing,
            title: 'Repair pages automatically',
            subtitle: 'Only sure fixes. Each can be undone in Incoming',
            trailing: Switch(
              value: !off,
              onChanged: (on) => unawaited(_claim(off: !on)),
            ),
            onTap: () => unawaited(_claim(off: !off)),
          ),
        ),
        if (!off) ...[
          AppTile(
            icon: Icons.devices_outlined,
            title: 'Repairs run on',
            subtitle: here
                ? '${healer.name} ($_thisDevice)'
                : healer?.name ?? 'No device yet. A phone takes over by itself',
          ),
          if (!here && _me != null)
            AppTile(
              key: const Key('repairs-claim'),
              icon: _phone ? Icons.smartphone : Icons.computer,
              title: 'Use $_thisDevice instead',
              subtitle: _phone
                  ? 'A phone does only the checks that read one page at a time'
                  : 'A computer does every check',
              onTap: () => unawaited(_claim()),
            ),
        ],
        if (state.line case final line?)
          AppTile(
            icon: Icons.history,
            title: 'Last repair run',
            subtitle: line.replaceFirst('Last repair run: ', ''),
          ),
        if (checks.isNotEmpty)
          AppSection(
            title: 'Checks',
            children: [
              for (final MapEntry(key: name, value: check) in checks)
                AppTile(
                  key: Key('repairs-check-$name'),
                  icon: check.stopped
                      ? Icons.pause_circle_outline
                      : Icons.check_circle_outline,
                  title: healDetectorLabel(name),
                  subtitle: check.never
                      ? 'You chose never to be asked'
                      : check.stopped
                      ? 'Stopped after $healDeclineLimit rejections in a row'
                      : _counts(check),
                  trailing: check.stopped
                      ? TextButton(
                          onPressed: () => unawaited(
                            _change(
                              () => resumeHealCheck(
                                widget.workspace.vault!.storage,
                                name,
                                device: widget.workspace.deviceId ?? 'unknown',
                                now: DateTime.now(),
                              ),
                            ),
                          ),
                          child: const Text('Turn on'),
                        )
                      : null,
                ),
            ],
          ),
      ],
    );
  }

  static String _counts(HealCheck check) => [
    if (check.fixed > 0) '${check.fixed} fixed',
    if (check.accepted > 0) '${check.accepted} accepted',
    if (check.declined > 0) '${check.declined} rejected',
    if (check.undone > 0) '${check.undone} undone',
  ].join(' · ');
}
