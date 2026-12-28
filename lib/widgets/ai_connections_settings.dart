// Surface: settingsAi
import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/values.dart' show slugify;

import '../ai/ai_settings.dart';
import '../ai/api_keys.dart';
import '../ai/connection_probe.dart' as connection_probe;
import '../ai/provider_presets.dart';
import '../ai/server_reach.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/remove_asks.dart';
import 'package:anthorum_ui/ds/snack.dart';

typedef ServerProbe =
    Future<connection_probe.ProbeResult> Function(
      String url, {
      String? key,
      String kind,
      HttpClient? client,
    });
typedef ModelTest =
    Future<connection_probe.ModelTestResult> Function(
      String url,
      String model, {
      String? key,
      String kind,
      HttpClient? client,
    });

class AiConnectionsSection extends StatefulWidget {
  const AiConnectionsSection({
    super.key,
    required this.settings,
    required this.onChanged,
    this.read,
    this.workerView = const {},
    this.probe = connection_probe.probeServer,
    this.testModel = connection_probe.testModel,
    this.onModelsChanged,
  });
  final AiSettings settings;

  /// The settings as they are kept now, for a server that is saved after the
  /// page was left.
  final Future<AiSettings> Function()? read;

  /// Answers false when the servers could not be saved.
  final FutureOr<dynamic> Function(AiSettings) onChanged;
  final Map<String, ({bool reachable, List<String> loaded})> workerView;
  final ServerProbe probe;
  final ModelTest testModel;
  final void Function(String id, List<connection_probe.ProbeModel> models)?
  onModelsChanged;

  @override
  State<AiConnectionsSection> createState() => _AiConnectionsSectionState();
}

class _AiConnectionsSectionState extends State<AiConnectionsSection> {
  final _probes = <String, connection_probe.ProbeResult>{};

  String _newId(String name) {
    final base = slugify(name, fallback: 'server');
    var id = base;
    var suffix = 2;
    while (widget.settings.connections.any((c) => c.id == id)) {
      id = '$base-${suffix++}';
    }
    return id;
  }

  /// The key goes with its server.
  Future<void> _forgetKey(AiConnection server) async {
    try {
      await writeApiKey(server.id, server.url, null);
    } catch (error, stack) {
      if (mounted) {
        showError(
          ScaffoldMessenger.of(context),
          'remove the saved key',
          error,
          stack: stack,
        );
      }
    }
  }

  Future<void> _edit(AiConnection? connection, {ProviderPreset? preset}) async {
    connection_probe.ProbeResult? latest;
    String? latestUrl;
    final saved = await showAppSheet<_ConnectionEdit>(
      context,
      isScrollControlled: true,
      builder: (_) => _ConnectionEditor(
        connection: connection,
        preset: preset,
        initialProbe: connection == null ? null : _probes[connection.id],
        probe: widget.probe,
        testModel: widget.testModel,
        onProbe: (url, result) {
          latest = result;
          latestUrl = url;
          if (!mounted || connection == null || connection.url != url) return;
          setState(() => _probes[connection.id] = result);
          widget.onModelsChanged?.call(connection.id, result.models);
        },
        onDelete: connection == null
            ? null
            : () {
                _probes.remove(connection.id);
                widget.onModelsChanged?.call(connection.id, const []);
                unawaited(
                  _change(
                    widget.settings.removeConnection(connection.id),
                    forget: connection,
                  ),
                );
              },
      ),
    );
    if (!mounted || saved == null) return;
    final next = saved.connection.id.isEmpty
        ? saved.connection.copyWith(id: _newId(saved.connection.label))
        : saved.connection;
    AiConnection? forget;
    if (saved.apiKey case final key?) {
      var written = false;
      try {
        // The editor is closed: a key store that never answers must not hold
        // back the server too.
        await writeApiKey(
          next.id,
          next.url,
          key,
        ).timeout(const Duration(minutes: 1));
        written = true;
      } catch (error, stack) {
        AppLog.instance?.record('save the API key', error, stack);
        if (mounted) {
          showSnack(
            context,
            'The server was saved, but not its key. Open it and enter the key '
            'again.',
          );
        }
      }
      // The page may be left by now: the server is saved all the same.
      if (written &&
          connection != null &&
          !sameApiKey(next.id, connection.url, next.url)) {
        forget = connection;
      }
    }
    if (latest != null && latestUrl == next.url) {
      _probes[next.id] = latest!;
      if (mounted) setState(() {});
      widget.onModelsChanged?.call(next.id, latest!.models);
    } else if (connection != null && connection.url != next.url) {
      _probes.remove(next.id);
      if (mounted) setState(() {});
      widget.onModelsChanged?.call(next.id, const []);
    }
    AiSettings? now;
    if (!mounted && widget.read != null) {
      try {
        now = await widget.read!();
      } catch (error, stack) {
        // Not over what is there: the list on this page may be old.
        AppLog.instance?.record('save the server', error, stack);
        return;
      }
    }
    await _change(
      (now ?? widget.settings).upsertConnection(next),
      forget: forget,
    );
  }

  /// The key of [forget] goes once the servers are saved without it: after a
  /// failed save the old address is still the one in use.
  Future<void> _change(AiSettings next, {AiConnection? forget}) async {
    final kept = await widget.onChanged(next);
    if (kept != false && forget != null) await _forgetKey(forget);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const ListTile(leading: Icon(Icons.dns_outlined), title: Text('Servers')),
      for (final cloud in [false, true])
        if (!cloud || widget.settings.connections.any((c) => c.cloud)) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(kSpace16, kSpace8, kSpace16, 0),
            child: Text(
              cloud ? 'Cloud (sends your text off-device)' : 'On this network',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          for (final connection in widget.settings.connections.where(
            (c) => c.cloud == cloud,
          ))
            ListTile(
              title: Text(
                connection.label.isEmpty ? connection.id : connection.label,
              ),
              subtitle: Text(connection.url),
              trailing: Icon(switch (_probes[connection.id]?.ok ??
                  widget.workerView[connection.id]?.reachable) {
                true => Icons.check_circle,
                false => Icons.error_outline,
                null => Icons.help_outline,
              }),
              onTap: () => _edit(connection),
            ),
        ],
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: kSpace16),
        child: PopupMenuButton<ProviderPreset>(
          tooltip: 'Add server',
          onSelected: (preset) =>
              _edit(null, preset: identical(preset, _other) ? null : preset),
          itemBuilder: (_) => [
            for (final preset in providerPresets)
              PopupMenuItem(
                value: preset,
                child: Text(
                  preset.cloud ? '${preset.label} (cloud)' : preset.label,
                ),
              ),
            const PopupMenuItem(value: _other, child: Text('Other server…')),
          ],
          child: const Chip(avatar: Icon(Icons.add), label: Text('Add server')),
        ),
      ),
    ],
  );
}

/// Menu entry for a server without a preset.
const _other = ProviderPreset('openai-compatible', '', '');

const _kinds = {
  'openai-compatible': 'OpenAI-compatible',
  'ollama': 'Ollama',
  'unsloth-studio': 'Unsloth Studio',
  'lm-studio': 'LM Studio',
  'anthropic': 'Anthropic',
};

class _ConnectionEditor extends StatefulWidget {
  const _ConnectionEditor({
    required this.connection,
    this.preset,
    required this.initialProbe,
    required this.probe,
    required this.testModel,
    required this.onProbe,
    this.onDelete,
  });
  final AiConnection? connection;
  final ProviderPreset? preset;
  final connection_probe.ProbeResult? initialProbe;
  final ServerProbe probe;
  final ModelTest testModel;
  final void Function(String url, connection_probe.ProbeResult result) onProbe;
  final VoidCallback? onDelete;
  @override
  State<_ConnectionEditor> createState() => _ConnectionEditorState();
}

class _ConnectionEdit {
  const _ConnectionEdit(this.connection, this.apiKey);
  final AiConnection connection;

  /// Null when the saved key stays as it is: the field was not touched, or it
  /// is empty at a new address.
  final String? apiKey;
}

class _ConnectionEditorState extends State<_ConnectionEditor> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(
    text: widget.connection?.label ?? widget.preset?.label,
  );
  late final _url = TextEditingController(
    text: widget.connection?.url ?? widget.preset?.url,
  );
  final _key = TextEditingController();
  bool _keyTyped = false;

  /// Why the field is empty although this device has a key.
  String? _keyNote;
  late String _kind =
      widget.preset?.kind ??
      (_kinds.containsKey(widget.connection?.kind)
          ? widget.connection!.kind
          : 'openai-compatible');

  /// Marked as cloud by hand. A public address is cloud without it.
  late bool _marked = switch (widget.connection) {
    final c? => c.markedCloud && !isPublicServer(c.url),
    null => false,
  };
  bool get _public => isPublicServer(normalizeConnectionUrl(_url.text));
  late connection_probe.ProbeResult? _result = widget.initialProbe;
  connection_probe.ModelTestResult? _test;
  String? _model;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.connection case final server?) _keyShown = _showKey(server);
  }

  static const _unreadKey =
      'The saved key could not be read. It stays unless you enter another one. '
      'With another address, enter the key again.';

  /// Ends when the saved key is in its field.
  Future<void> _keyShown = Future.value();

  Future<void> _showKey(AiConnection server) async {
    final saved = await readApiKey(server.id, server.url);
    if (!mounted || _keyTyped || _keyNote != null) return;
    if (saved.key case final key?) _key.text = key;
    if (saved.failed || saved.old) {
      setState(
        () => _keyNote = saved.failed
            ? _unreadKey
            : 'Enter the key again: this device now keeps a key together with '
                  'the address of its server.',
      );
    }
  }

  /// The key to save, or null to leave the saved one alone. A key the person
  /// sees here moves with the address they changed.
  String? _keyToSave() {
    final server = widget.connection;
    if (_keyTyped || server == null) return _key.text;
    return _moved && _key.text.isNotEmpty ? _key.text : null;
  }

  bool get _moved => switch (widget.connection) {
    final server? => normalizeConnectionUrl(_url.text) != server.url,
    null => false,
  };

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _probe() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final url = normalizeConnectionUrl(_url.text);
    final result = await widget.probe(url, key: _key.text, kind: _kind);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _result = result;
      _model = result.models.map((m) => m.id).contains(_model)
          ? _model
          : result.models.firstOrNull?.id;
      _test = null;
    });
    widget.onProbe(url, result);
  }

  Future<void> _testModel() async {
    if (!_form.currentState!.validate() || _model == null) return;
    setState(() => _busy = true);
    final result = await widget.testModel(
      normalizeConnectionUrl(_url.text),
      _model!,
      key: _key.text,
      kind: _kind,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _test = result;
    });
  }

  Future<void> _delete() async {
    final confirmed = await confirmDeleteServer(context);
    if (!mounted || confirmed != true) return;
    widget.onDelete!();
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final models = {
      for (final model in _result?.models ?? <connection_probe.ProbeModel>[])
        model.id: model,
    }.values.toList();
    return AppSheet.body(
      title: widget.connection == null ? 'Add server' : 'Edit server',
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          kSpace16,
          0,
          kSpace16,
          kSpace16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                controller: _name,
                enabled: !_busy,
                decoration: const InputDecoration(labelText: 'Name'),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Enter a name'
                    : null,
              ),
              TextFormField(
                controller: _url,
                enabled: !_busy,
                decoration: const InputDecoration(labelText: 'Server URL'),
                validator: (value) => validateConnectionUrl(value ?? ''),
                onChanged: (_) => setState(() {
                  _result = null;
                  _model = null;
                  _test = null;
                }),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Cloud server'),
                subtitle: Text(
                  _public
                      ? 'This address is on the internet: your text leaves '
                            'your network'
                      : 'Turn on if this server passes your text on to the '
                            'internet',
                ),
                value: _public || _marked,
                onChanged: _busy || _public
                    ? null
                    : (value) => setState(() => _marked = value),
              ),
              DropdownButtonFormField<String>(
                initialValue: _kind,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Kind'),
                items: [
                  for (final kind in _kinds.entries)
                    DropdownMenuItem(value: kind.key, child: Text(kind.value)),
                ],
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _kind = value!),
              ),
              TextFormField(
                controller: _key,
                enabled: !_busy,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: 'API key',
                  helperText: _keyNote,
                  helperMaxLines: 4,
                ),
                onChanged: (_) => _keyTyped = true,
              ),
              TextButton(
                onPressed: _busy ? null : _probe,
                child: const Text('Test connection'),
              ),
              if (_busy) const LinearProgressIndicator(),
              if (_result case final result?) ...[
                Text(
                  result.ok
                      ? 'Reachable · ${result.latencyMs} ms'
                      : result.error ?? 'Cannot connect',
                ),
                for (final model in models)
                  Text(
                    '${model.id}${model.loaded == null
                        ? ''
                        : model.loaded!
                        ? ' · loaded'
                        : ' · not loaded'}${model.contextLength == null ? '' : ' · context ${model.contextLength}'}',
                  ),
              ],
              if (models.isNotEmpty) ...[
                DropdownButtonFormField<String>(
                  key: ValueKey(models.map((m) => m.id).join('|')),
                  initialValue: _model ?? models.first.id,
                  decoration: const InputDecoration(labelText: 'Test model'),
                  isExpanded: true,
                  items: [
                    for (final model in models)
                      DropdownMenuItem(value: model.id, child: Text(model.id)),
                  ],
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _model = value),
                ),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () {
                          _model ??= models.first.id;
                          _testModel();
                        },
                  child: const Text('Test model'),
                ),
              ],
              if (_test case final result?)
                Text(
                  result.ok
                      ? '${result.reply} · ${result.latencyMs} ms'
                      : result.error ?? 'Cannot connect',
                ),
              Wrap(
                spacing: kSpace8,
                children: [
                  if (widget.onDelete != null)
                    TextButton(
                      onPressed: _busy ? null : _delete,
                      child: const Text('Delete'),
                    ),
                  FilledButton(
                    onPressed: _busy
                        ? null
                        : () async {
                            if (!_form.currentState!.validate()) return;
                            // A changed address takes the saved key along.
                            setState(() => _busy = true);
                            await _keyShown.timeout(
                              const Duration(seconds: 10),
                              onTimeout: () => _keyNote = _unreadKey,
                            );
                            if (!context.mounted) return;
                            setState(() => _busy = false);
                            // Left while the password store was asking.
                            if (ModalRoute.of(context)?.isCurrent == false) {
                              return;
                            }
                            // The key would stay behind with the old address.
                            if (_keyNote != null && !_keyTyped && _moved) {
                              showSnack(
                                context,
                                'Enter the key again: the address is another '
                                'one now.',
                              );
                              return;
                            }
                            Navigator.pop(
                              context,
                              _ConnectionEdit(
                                AiConnection(
                                  id: widget.connection?.id ?? '',
                                  label: _name.text.trim(),
                                  url: normalizeConnectionUrl(_url.text),
                                  kind: _kind,
                                  cloud: _public || _marked,
                                ),
                                _keyToSave(),
                              ),
                            );
                          },
                    child: const Text('Save'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
