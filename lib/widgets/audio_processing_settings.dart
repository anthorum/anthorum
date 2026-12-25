import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart' show UnreadableSettings;
import 'package:material_ui/material_ui.dart';

import '../ai/ai_settings.dart';
import '../audio/processing_policy.dart';
import 'ai_connections_settings.dart';
import 'ai_priority_settings.dart';
import 'processing_policy_editor.dart';
import 'processing_screen.dart';
import 'snack.dart';
import 'constants.dart';

enum AiSettingsSection { all, servers, audio, articles, screenshots, enrich }

/// Settings section: when audio is transcribed and which languages it is
/// translated into. Works on any platform because the policy file syncs; the
/// worker that obeys it runs on the computer.
class AudioProcessingSettings extends StatefulWidget {
  const AudioProcessingSettings({
    super.key,
    required this.read,
    required this.write,
    required this.processNow,
    this.onOpenProcessing,
    this.section = AiSettingsSection.all,
    this.readAi,
    this.writeAi,
    this.readWorkers,
    this.onOpenServers,
  });

  final Future<AudioPolicy> Function() read;
  final Future<void> Function(AudioPolicy) write;
  final Future<void> Function() processNow;
  final VoidCallback? onOpenProcessing;
  final AiSettingsSection section;
  final Future<AiSettings> Function()? readAi;
  final Future<void> Function(AiSettings)? writeAi;
  final Future<List<WorkerStatus>> Function()? readWorkers;

  /// Opens the page with the server list, from a section that has none.
  final void Function(BuildContext context)? onOpenServers;

  @override
  State<AudioProcessingSettings> createState() =>
      _AudioProcessingSettingsState();
}

class _AudioProcessingSettingsState extends State<AudioProcessingSettings> {
  AudioPolicy? _policy;
  Object? _policyError;
  bool _busy = false;
  AiSettings? _ai;
  Object? _aiError;
  List<WorkerStatus> _workers = const [];
  Timer? _workerTimer;
  bool _aiBusy = false;
  final _discoveredModels = <String, List<String>>{};

  bool get _aiEnabled => widget.readAi != null && widget.writeAi != null;

  bool show(AiSettingsSection section) =>
      widget.section == AiSettingsSection.all || widget.section == section;

  @override
  void initState() {
    super.initState();
    if (_aiEnabled) {
      unawaited(_loadAi());
      unawaited(_refreshWorkers());
      _workerTimer = Timer.periodic(
        const Duration(seconds: 30),
        (_) => unawaited(_refreshWorkers()),
      );
    }
    unawaited(_loadPolicy());
  }

  Future<void> _loadPolicy() async {
    try {
      final policy = await widget.read();
      if (mounted) {
        setState(() {
          _policy = policy;
          _policyError = null;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _policyError = error);
    }
  }

  @override
  void dispose() {
    _workerTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadAi() async {
    try {
      final settings = await widget.readAi!();
      if (mounted) {
        setState(() {
          _ai = settings;
          _aiError = null;
        });
      }
    } catch (error) {
      // _ai stays null so no save path exists from unread defaults.
      if (mounted) setState(() => _aiError = error);
    }
  }

  Future<void> _refreshWorkers() async {
    final read = widget.readWorkers;
    if (read == null) return;
    try {
      final workers = await read();
      if (mounted) setState(() => _workers = workers);
    } catch (_) {
      // Keep the last heartbeat if storage is temporarily unavailable.
    }
  }

  Future<void> _saveAi(AiSettings next) async {
    final previous = _ai;
    setState(() {
      _ai = next;
      _aiBusy = true;
    });
    try {
      await widget.writeAi!(next);
    } catch (error) {
      if (mounted) {
        setState(() => _ai = previous);
        showSnack(context, 'Could not save: $error');
      }
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  String _relativeTime(DateTime? seen, DateTime now) {
    if (seen == null) return 'an unknown time';
    final age = now.difference(seen);
    if (age.inMinutes < 1) return 'less than a minute';
    if (age.inHours < 1) {
      return '${age.inMinutes} minute${age.inMinutes == 1 ? '' : 's'}';
    }
    if (age.inDays < 1) {
      return '${age.inHours} hour${age.inHours == 1 ? '' : 's'}';
    }
    return '${age.inDays} day${age.inDays == 1 ? '' : 's'}';
  }

  Widget _workerStatus() {
    final now = DateTime.now();
    final online = _workers.where((worker) => worker.isOnline(now: now));
    final worker = online.firstOrNull ?? _workers.firstOrNull;
    final isOnline = worker?.isOnline(now: now) ?? false;
    return ListTile(
      leading: Icon(
        isOnline ? Icons.computer : Icons.computer_outlined,
        color: isOnline ? null : Theme.of(context).disabledColor,
      ),
      title: Text(
        worker == null
            ? 'No computer is processing yet. Start the Anthorum worker on your computer.'
            : isOnline
            ? '${worker.host} online'
            : '${worker.host} last seen ${_relativeTime(worker.lastSeen, now)} ago (offline)',
      ),
    );
  }

  String? _serverStatus(AiSettings settings) {
    final connection = settings.translate.connection == null
        ? settings.defaultConnection
        : settings.connections
              .where((c) => c.id == settings.translate.connection)
              .firstOrNull;
    if (connection == null) return null;
    final probes = _workers.where(
      (worker) => worker.connections.containsKey(connection.id),
    );
    final now = DateTime.now();
    final worker =
        probes.where((w) => w.isOnline(now: now)).firstOrNull ??
        probes.firstOrNull;
    if (worker == null) return null;
    final probe = worker.connections[connection.id]!;
    final label = connection.label.isEmpty ? connection.id : connection.label;
    return probe.reachable
        ? 'Server $label: reachable, models: ${probe.loaded.map((id) => id.split('/').last).join(', ')}'
        : 'Server $label: not reachable';
  }

  Map<String, ({bool reachable, List<String> loaded})> get _workerView {
    final now = DateTime.now();
    final online = _workers.where((w) => w.isOnline(now: now)).toList()
      ..sort((a, b) => a.lastSeen!.compareTo(b.lastSeen!));
    return {for (final worker in online) ...worker.connections};
  }

  Widget _translationOverrides(AiSettings ai) {
    final task = ai.translate;
    final models = <String>{
      ...?_discoveredModels[task.connection],
      ...?_workerView[task.connection]?.loaded,
      if (task.model != null) task.model!,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: kSpace16,
        vertical: kSpace8,
      ),
      child: Column(
        children: [
          DropdownButtonFormField<String>(
            key: ValueKey(
              'server:${task.connection}:${ai.connections.map((c) => c.id).join('|')}',
            ),
            initialValue: ai.connections.any((c) => c.id == task.connection)
                ? task.connection
                : null,
            decoration: const InputDecoration(labelText: 'Server'),
            isExpanded: true,
            items: [
              const DropdownMenuItem(
                value: null,
                child: Text('Default (set on your computer)'),
              ),
              for (final connection in ai.connections)
                DropdownMenuItem(
                  value: connection.id,
                  child: Text(
                    connection.label.isEmpty ? connection.id : connection.label,
                  ),
                ),
            ],
            onChanged: _aiBusy
                ? null
                : (value) => unawaited(
                    _saveAi(
                      ai.copyWith(translate: task.copyWith(connection: value)),
                    ),
                  ),
          ),
          DropdownButtonFormField<String>(
            key: ValueKey(
              'model:${task.connection}:${task.model}:${task.quality}:${models.join('|')}',
            ),
            initialValue: task.model,
            decoration: const InputDecoration(labelText: 'Model'),
            isExpanded: true,
            items: [
              DropdownMenuItem(
                value: null,
                child: Text(
                  'Auto (${translateModelFor(task.copyWith(model: null))})',
                ),
              ),
              for (final model in models)
                DropdownMenuItem(value: model, child: Text(model)),
            ],
            onChanged: _aiBusy
                ? null
                : (value) => unawaited(
                    _saveAi(
                      ai.copyWith(translate: task.copyWith(model: value)),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _serverTaskBlock({
    required String title,
    required String description,
    required AiSettings ai,
    required AiServerTask task,
    required ValueChanged<AiServerTask> onChanged,
  }) {
    final connection = task.connection ?? ai.defaultConnection?.id;
    final models = <String>{
      ...?_discoveredModels[connection],
      ...?_workerView[connection]?.loaded,
      if (task.model != null) task.model!,
    };
    return Padding(
      key: ValueKey(title),
      padding: const EdgeInsets.symmetric(
        horizontal: kSpace16,
        vertical: kSpace8,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(),
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          Text(description, style: Theme.of(context).textTheme.bodySmall),
          DropdownButtonFormField<String>(
            key: ValueKey(
              '$title:server:${task.connection}:${ai.connections.map((c) => c.id).join('|')}',
            ),
            initialValue: ai.connections.any((c) => c.id == task.connection)
                ? task.connection
                : null,
            decoration: const InputDecoration(labelText: 'Server'),
            isExpanded: true,
            items: [
              const DropdownMenuItem(
                value: null,
                child: Text('Default server'),
              ),
              for (final connection in ai.connections)
                DropdownMenuItem(
                  value: connection.id,
                  child: Text(
                    connection.label.isEmpty ? connection.id : connection.label,
                  ),
                ),
            ],
            onChanged: _aiBusy
                ? null
                : (value) => onChanged(task.copyWith(connection: value)),
          ),
          DropdownButtonFormField<String>(
            key: ValueKey(
              '$title:model:$connection:${task.model}:${models.join('|')}',
            ),
            initialValue: task.model,
            decoration: const InputDecoration(labelText: 'Model'),
            isExpanded: true,
            items: [
              const DropdownMenuItem(
                value: null,
                child: Text('Auto (default)'),
              ),
              for (final model in models)
                DropdownMenuItem(value: model, child: Text(model)),
            ],
            onChanged: _aiBusy
                ? null
                : (value) => onChanged(task.copyWith(model: value)),
          ),
        ],
      ),
    );
  }

  Widget _qualityRow({
    required String title,
    required AiTask task,
    required String model,
    required ValueChanged<String> onChanged,
    String? serverStatus,
  }) => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: kSpace16,
      vertical: kSpace8,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title),
        const SizedBox(height: kSpace4),
        SegmentedButton<String>(
          // The tick took the room of "Balanced" on a phone.
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: 'fast', label: Text('Fast')),
            ButtonSegment(value: 'balanced', label: Text('Balanced')),
            ButtonSegment(value: 'best', label: Text('Best')),
          ],
          selected: {task.quality},
          onSelectionChanged: _aiBusy
              ? null
              : (values) => onChanged(values.single),
        ),
        Text(model, style: Theme.of(context).textTheme.bodySmall),
        if (serverStatus != null)
          Text(serverStatus, style: Theme.of(context).textTheme.bodySmall),
      ],
    ),
  );

  Future<void> _save(AudioPolicy next) async {
    final previous = _policy;
    setState(() {
      _policy = next;
      _busy = true;
    });
    try {
      await widget.write(next);
    } catch (error) {
      if (mounted) {
        setState(() => _policy = previous);
        showSettingsError(context, 'Could not save', error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// A settings file that could not be read, and the way on.
  Widget _unreadable(
    String title,
    Object error,
    Future<void> Function() again,
  ) => ListTile(
    leading: const Icon(Icons.error_outline),
    title: Text(title),
    subtitle: Text('Could not read them: $error'),
    trailing: switch (error) {
      // A damaged file stays damaged however often it is read.
      final UnreadableSettings damaged when !damaged.newer => TextButton(
        onPressed: () async {
          await startSettingsAgain(context, damaged);
          if (mounted) await again();
        },
        child: const Text('Start again'),
      ),
      _ => TextButton(
        onPressed: () => unawaited(again()),
        child: const Text('Retry'),
      ),
    },
  );

  Future<void> _processNow() async {
    try {
      await widget.processNow();
      if (mounted) showProcessingQueued(context, widget.onOpenProcessing);
    } catch (error) {
      if (mounted) showSnack(context, '$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _policy;
    if (_aiEnabled && _ai == null && _aiError != null) {
      return _unreadable('AI settings unavailable', _aiError!, () {
        setState(() => _aiError = null);
        return _loadAi();
      });
    }
    if (p == null && _policyError != null) {
      return _unreadable('Audio settings unavailable', _policyError!, () {
        setState(() => _policyError = null);
        return _loadPolicy();
      });
    }
    if (p == null || (_aiEnabled && _ai == null)) {
      return const ListTile(
        leading: Icon(Icons.graphic_eq),
        title: Text('Audio'),
        subtitle: Text('Loading…'),
      );
    }

    final aiWidgets = <Widget>[];
    if (_aiEnabled && _ai != null) {
      final ai = _ai!;
      if (show(AiSettingsSection.servers)) {
        aiWidgets.addAll([
          _workerStatus(),
          AiConnectionsSection(
            settings: ai,
            workerView: _workerView,
            onChanged: (next) => unawaited(_saveAi(next)),
            onModelsChanged: (id, models) => setState(
              () => _discoveredModels[id] = models.map((m) => m.id).toList(),
            ),
          ),
          if (ai.connections.isNotEmpty)
            AiPrioritySection(
              settings: ai,
              onChanged: (next) => unawaited(_saveAi(next)),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: kSpace16,
              vertical: kSpace8,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Preset'),
                const SizedBox(height: kSpace4),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                      value: 'light',
                      label: Text('Light'),
                      tooltip: 'small + 9b models, fast',
                    ),
                    ButtonSegment(
                      value: 'best',
                      label: Text('Best'),
                      tooltip: 'large models',
                    ),
                    ButtonSegment(
                      value: 'custom',
                      label: Text('Custom'),
                      enabled: false,
                    ),
                  ],
                  selected: {ai.preset?.name ?? 'custom'},
                  onSelectionChanged: _aiBusy
                      ? null
                      : (values) => unawaited(
                          _saveAi(
                            ai.withPreset(
                              AiPreset.values.byName(values.single),
                            ),
                          ),
                        ),
                ),
                Text(
                  'Light: fastest. Best: most accurate. '
                  'Servers stay as you set them; model overrides reset.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ]);
      }
      if (show(AiSettingsSection.audio)) {
        aiWidgets.addAll([
          _qualityRow(
            title: 'Transcription quality',
            task: ai.transcribe,
            model: whisperModelFor(ai.transcribe),
            onChanged: (quality) => unawaited(
              _saveAi(
                ai.copyWith(
                  transcribe: ai.transcribe.copyWith(quality: quality),
                ),
              ),
            ),
          ),
          _qualityRow(
            title: 'Translation quality',
            task: ai.translate,
            model: translateModelFor(ai.translate),
            serverStatus: _serverStatus(ai),
            onChanged: (quality) => unawaited(
              _saveAi(
                ai.copyWith(translate: ai.translate.copyWith(quality: quality)),
              ),
            ),
          ),
          _translationOverrides(ai),
        ]);
      }
      if (ai.connections.isEmpty &&
          (show(AiSettingsSection.articles) ||
              show(AiSettingsSection.screenshots) ||
              show(AiSettingsSection.enrich))) {
        final listAbove = widget.section == AiSettingsSection.all;
        aiWidgets.add(
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: kSpace16,
              vertical: kSpace8,
            ),
            child: Text(
              listAbove
                  ? 'Add a server above to choose where this runs'
                  : 'No AI server yet. Add one to choose where this runs.',
            ),
          ),
        );
        final open = widget.onOpenServers;
        if (!listAbove && open != null) {
          aiWidgets.add(
            TextButton(
              onPressed: () => open(context),
              child: const Text('Open Servers'),
            ),
          );
        }
      } else if (ai.connections.isNotEmpty) {
        if (show(AiSettingsSection.articles)) {
          aiWidgets.add(
            _serverTaskBlock(
              title: 'Articles',
              description: 'Fetches pages and writes the article text',
              ai: ai,
              task: ai.articles,
              onChanged: (task) =>
                  unawaited(_saveAi(ai.copyWith(articles: task))),
            ),
          );
          aiWidgets.add(
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: kSpace16),
              child: DropdownButtonFormField<String>(
                key: ValueKey('articles:mode:${ai.articles.mode}'),
                initialValue: switch (ai.articles.mode) {
                  'watch' || 'schedule' => ai.articles.mode,
                  _ => 'off',
                },
                decoration: const InputDecoration(
                  labelText: 'Links in your day log',
                  helperText:
                      'Saved as articles; each link then points to its article. '
                      'Magic > Save links as articles does it right now.',
                  helperMaxLines: 3,
                ),
                isExpanded: true,
                items: const [
                  DropdownMenuItem(
                    value: 'off',
                    child: Text('Off (only when I ask)'),
                  ),
                  DropdownMenuItem(
                    value: 'watch',
                    child: Text('A few minutes after you stop writing'),
                  ),
                  DropdownMenuItem(
                    value: 'schedule',
                    child: Text('Every night at 03:00'),
                  ),
                ],
                onChanged: _aiBusy
                    ? null
                    : (value) => unawaited(
                        _saveAi(
                          ai.copyWith(
                            articles: ai.articles.copyWith(mode: value),
                          ),
                        ),
                      ),
              ),
            ),
          );
        }
        if (show(AiSettingsSection.screenshots)) {
          aiWidgets.add(
            _serverTaskBlock(
              title: 'Screenshots',
              description: 'Reads screenshot text and tags',
              ai: ai,
              task: ai.screenshots,
              onChanged: (task) =>
                  unawaited(_saveAi(ai.copyWith(screenshots: task))),
            ),
          );
        }
        if (show(AiSettingsSection.enrich)) {
          void save(AiServerTask task) =>
              unawaited(_saveAi(ai.copyWith(enrich: task)));
          aiWidgets.add(
            _serverTaskBlock(
              title: 'Links',
              description:
                  'Finds people, places and topics in your day log and '
                  'suggests links. Your text is never changed without you.',
              ai: ai,
              task: ai.enrich,
              onChanged: save,
            ),
          );
          aiWidgets.add(
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: kSpace16),
              child: DropdownButtonFormField<String>(
                key: ValueKey('enrich:mode:${ai.enrich.mode}'),
                initialValue: ai.enrich.mode ?? 'off',
                decoration: const InputDecoration(labelText: 'Run'),
                isExpanded: true,
                items: const [
                  DropdownMenuItem(value: 'off', child: Text('Off')),
                  DropdownMenuItem(
                    value: 'watch',
                    child: Text('A few minutes after you stop writing'),
                  ),
                  DropdownMenuItem(
                    value: 'schedule',
                    child: Text('Every night at 03:00'),
                  ),
                ],
                onChanged: _aiBusy
                    ? null
                    : (value) => save(ai.enrich.copyWith(mode: value)),
              ),
            ),
          );
          aiWidgets.add(
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: kSpace16),
              child: DropdownButtonFormField<String>(
                key: ValueKey(
                  'enrich:fallback:${ai.enrichFallback}:${ai.connections.map((c) => c.id).join('|')}',
                ),
                initialValue:
                    ai.connections.any((c) => c.id == ai.enrichFallback)
                    ? ai.enrichFallback
                    : null,
                decoration: const InputDecoration(
                  labelText: 'If that server is down',
                ),
                isExpanded: true,
                items: [
                  const DropdownMenuItem(value: null, child: Text('Wait')),
                  for (final connection in ai.connections)
                    if (connection.id !=
                        (ai.enrich.connection ?? ai.defaultConnection?.id))
                      DropdownMenuItem(
                        value: connection.id,
                        child: Text(
                          'Use ${connection.label.isEmpty ? connection.id : connection.label}',
                        ),
                      ),
                ],
                onChanged: _aiBusy
                    ? null
                    : (value) => unawaited(
                        _saveAi(ai.copyWith(enrichFallback: value)),
                      ),
              ),
            ),
          );
        }
      }
    }

    if (widget.section == AiSettingsSection.servers ||
        widget.section == AiSettingsSection.articles ||
        widget.section == AiSettingsSection.screenshots ||
        widget.section == AiSettingsSection.enrich) {
      return Column(children: aiWidgets);
    }

    return ProcessingPolicyEditor(
      icon: Icons.graphic_eq,
      title: 'Audio',
      onTheFly: p.onTheFly,
      scheduled: p.scheduled,
      time: p.time,
      busy: _busy,
      status:
          'Done by the worker on your computer. Anything you request '
          'by hand in the audio screen runs at once.',
      onChanged: (fly, sched, time) =>
          _save(p.copyWith(onTheFly: fly, scheduled: sched, time: time)),
      onProcessNow: () => unawaited(_processNow()),
      extras: [
        ...aiWidgets,
        if (show(AiSettingsSection.audio)) ...[
          CheckboxListTile(
            value: p.transcribe,
            title: const Text('Transcribe automatically'),
            onChanged: _busy ? null : (v) => _save(p.copyWith(transcribe: v)),
          ),
          const ListTile(title: Text('Translations: ru, en, pt (always)')),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: kSpace16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Full text in each of these languages',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                Wrap(
                  spacing: kSpace8,
                  children: [
                    for (final l in p.translateTo)
                      InputChip(
                        label: Text(kLanguageNames[l] ?? l),
                        onDeleted: () => _save(
                          p.copyWith(
                            translateTo: p.translateTo
                                .where((v) => v != l)
                                .toList(),
                          ),
                        ),
                      ),
                    MenuAnchor(
                      menuChildren: [
                        for (final e in kLanguageNames.entries)
                          if (!p.translateTo.contains(e.key))
                            MenuItemButton(
                              onPressed: () => _save(
                                p.copyWith(
                                  translateTo: [...p.translateTo, e.key],
                                ),
                              ),
                              child: Text(e.value),
                            ),
                      ],
                      builder: (context, controller, child) => ActionChip(
                        avatar: const Icon(Icons.add),
                        label: const Text('Add language'),
                        onPressed: () => controller.isOpen
                            ? controller.close()
                            : controller.open(),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: kSpace4),
        ],
      ],
    );
  }
}
