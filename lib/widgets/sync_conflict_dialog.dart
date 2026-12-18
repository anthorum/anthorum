import 'package:material_ui/material_ui.dart';

import '../nextcloud_sync.dart';
import '../nextcloud_sync/conflict_choice.dart';
import 'app_icons.dart';
import 'constants.dart';

/// Full-screen "Resolve sync conflict" view: the file, a hint about how the
/// two copies relate, a choice of side, and an editable final version.
///
/// Pops `true` when the person saves a resolution, `false` on Cancel. The
/// chosen side is in [selected] and the edited text in [merged].
class SyncConflictDialog extends StatelessWidget {
  const SyncConflictDialog({
    super.key,
    required this.path,
    required this.shape,
    required this.selected,
    required this.merged,
    required this.localText,
    required this.remoteText,
    required this.localBytes,
    required this.remoteBytes,
    required this.remoteExists,
    this.remoteName = 'Nextcloud',
  });

  final String path;
  final ConflictShape shape;
  final ValueNotifier<SyncConflictResolution?> selected;
  final TextEditingController merged;
  final String? localText;
  final String? remoteText;

  /// Byte length of each side, or null when that side is deleted.
  final int? localBytes;
  final int? remoteBytes;
  final bool remoteExists;

  /// The other side: Nextcloud, or a paired device's name.
  final String remoteName;

  @override
  Widget build(BuildContext context) => Dialog.fullscreen(
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Resolve sync conflict'),
        leading: IconButton(
          tooltip: 'Cancel',
          onPressed: () => Navigator.pop(context, false),
          icon: const Icon(AppIcons.close),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(kSpace16),
        children: [
          Text(path, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: kSpace8),
          if (conflictShapeHint(shape, remote: remoteName)
              case final hint?) ...[
            Text(hint, style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: kSpace8),
          ],
          ValueListenableBuilder<SyncConflictResolution?>(
            valueListenable: selected,
            builder: (context, value, _) => RadioGroup<SyncConflictResolution>(
              groupValue: value,
              onChanged: (next) {
                if (next == null) return;
                selected.value = next;
                if (next == SyncConflictResolution.keepLocal &&
                    localText != null) {
                  merged.text = localText!;
                } else if (next == SyncConflictResolution.keepRemote &&
                    remoteText != null) {
                  merged.text = remoteText!;
                } else if (next == SyncConflictResolution.merge &&
                    localText != null &&
                    remoteText != null) {
                  merged.text = keepBothLines(localText!, remoteText!);
                }
              },
              child: Column(
                children: [
                  RadioListTile<SyncConflictResolution>(
                    value: SyncConflictResolution.keepLocal,
                    title: Text(
                      localBytes != null
                          ? 'Keep this device version'
                          : 'Keep deletion from this device',
                    ),
                    subtitle: Text(
                      conflictSideLabel(
                        shape,
                        isLocal: true,
                        text: localText,
                        byteLength: localBytes,
                      ),
                    ),
                  ),
                  RadioListTile<SyncConflictResolution>(
                    value: SyncConflictResolution.keepRemote,
                    title: Text(switch ((remoteExists, remoteName)) {
                      (true, 'Nextcloud') => 'Keep Nextcloud version',
                      (true, _) => "Keep $remoteName's version",
                      (false, _) => 'Keep deletion from $remoteName',
                    }),
                    subtitle: Text(
                      conflictSideLabel(
                        shape,
                        isLocal: false,
                        text: remoteText,
                        byteLength: remoteBytes,
                      ),
                    ),
                  ),
                  if (localText != null && remoteText != null)
                    const RadioListTile<SyncConflictResolution>(
                      value: SyncConflictResolution.merge,
                      title: Text('Keep both'),
                      subtitle: Text('Lines from each copy, to edit below'),
                    ),
                ],
              ),
            ),
          ),
          if (localText != null && remoteText != null) ...[
            const SizedBox(height: kSpace16),
            Text(
              'Final version',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: kSpace8),
            TextField(
              controller: merged,
              minLines: 12,
              maxLines: null,
              style: const TextStyle(
                fontFamily: kMonoFontFamily,
                fontFamilyFallback: kMonoFontFallback,
              ),
              decoration: const InputDecoration(border: kFieldBorder),
              onChanged: (_) => selected.value = SyncConflictResolution.merge,
            ),
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(kSpace12),
          child: ValueListenableBuilder<SyncConflictResolution?>(
            valueListenable: selected,
            builder: (context, value, _) => FilledButton.icon(
              // Disabled until a side is chosen: with nothing preselected
              // there is no safe action to take on the user's behalf.
              onPressed: value == null
                  ? null
                  : () => Navigator.pop(context, true),
              icon: const Icon(Icons.check),
              label: Text(
                value == null ? 'Choose a version to keep' : 'Save resolution',
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
