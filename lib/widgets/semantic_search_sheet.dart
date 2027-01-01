import 'dart:async';

import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:material_ui/material_ui.dart';

import '../retrieval/semantic_search_controller.dart';

/// The semantic model: its state, and the button to fetch it.
Future<void> showSemanticSheet(
  BuildContext context,
  SemanticSearchController controller,
) => showAppSheet<void>(
  context,
  builder: (context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      final state = controller.state;
      final installed = state is SemanticReady || state is SemanticIndexing;
      return AppSheet(
        title: 'Search by meaning',
        children: [
          Text(switch (state) {
            SemanticNotInstalled() => 'Not installed',
            SemanticDownloading(:final progress) =>
              'Downloading ${(progress * 100).round()}%',
            SemanticIndexing(:final done, :final pending) =>
              'Indexing: $done done, $pending pending',
            SemanticReady(:final skipped) =>
              skipped == 0 ? 'Ready' : 'Ready, without $skipped passages',
            SemanticError(:final message) => message,
          }),
          const SizedBox(height: kSpace12),
          if (state case SemanticDownloading(:final progress)) ...[
            LinearProgressIndicator(value: progress),
            TextButton(
              onPressed: controller.cancel,
              child: const Text('Cancel'),
            ),
          ] else if (!installed)
            FilledButton(
              onPressed: () async {
                final ok = await showConfirmDialog(
                  context,
                  title: 'Download the model for search by meaning?',
                  message:
                      'It downloads once from Hugging Face and works offline afterwards.',
                  confirmLabel: 'Download',
                );
                if (ok) unawaited(controller.download());
              },
              child: const Text('Download model (252 MB)'),
            ),
        ],
      );
    },
  ),
);
