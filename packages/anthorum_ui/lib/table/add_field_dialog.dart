// Surface: tables
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/table.dart' show ColumnType;
import 'package:anthorum_core/anthorum_core.dart'
    show AddFieldStatus, scanCollectionSlug, transliterationVariants;

import '../ds/constants.dart';
import '../ds/field_type_icons.dart';
import '../ds/snack.dart';

typedef _Type = ({String label, String slot, ColumnType column});

const _types = <_Type>[
  (label: 'Text', slot: 'string', column: ColumnType.text),
  (label: 'Number', slot: 'number', column: ColumnType.number),
  (label: 'Date', slot: 'date', column: ColumnType.date),
  (label: 'Checkbox', slot: 'boolean', column: ColumnType.checkbox),
  (label: 'Select', slot: 'string', column: ColumnType.select),
  (label: 'Multi-select', slot: 'string', column: ColumnType.multiSelect),
  (label: 'Link to', slot: 'entity', column: ColumnType.entity),
  (label: 'URL', slot: 'url', column: ColumnType.url),
  (label: 'Email', slot: 'email', column: ColumnType.email),
];

/// The name a field with [label] has in the notes: ASCII letters, digits and
/// underscores, a letter first. The label itself stays as typed.
String fieldKey(String label) {
  final spelled = transliterationVariants(
    label.trim().toLowerCase(),
  ).firstWhere((v) => !_cyrillic.hasMatch(v), orElse: () => label);
  final key = scanCollectionSlug(spelled).replaceAll('-', '_');
  if (RegExp('^[a-z]').hasMatch(key)) return key;
  if (key.isNotEmpty) return 'field_$key';
  // No letter has an ASCII spelling: the same label gives the same name.
  return [
    'field',
    for (final rune in label.trim().runes) rune.toRadixString(16),
  ].join('_');
}

final _cyrillic = RegExp('[а-яё]');

/// Opens the dialog used to add a field to a database kind, or to a board,
/// which offers only [types]. [kinds] are offered for what a link leads to.
Future<void> showAddFieldDialog(
  BuildContext context, {
  Iterable<String> kinds = const [],
  Set<ColumnType>? types,
  required Future<AddFieldStatus> Function({
    required String key,
    required String type,
    String? label,
    List<String> options,
    bool multiple,
    String? range,
  })
  onAdd,
}) => showDialog<void>(
  context: context,
  builder: (_) =>
      _AddFieldDialog(host: context, kinds: kinds, types: types, onAdd: onAdd),
);

// Frame: db_add_field
class _AddFieldDialog extends StatefulWidget {
  const _AddFieldDialog({
    required this.host,
    required this.kinds,
    required this.types,
    required this.onAdd,
  });

  final BuildContext host;
  final Iterable<String> kinds;
  final Set<ColumnType>? types;
  final Future<AddFieldStatus> Function({
    required String key,
    required String type,
    String? label,
    List<String> options,
    bool multiple,
    String? range,
  })
  onAdd;

  @override
  State<_AddFieldDialog> createState() => _AddFieldDialogState();
}

class _AddFieldDialogState extends State<_AddFieldDialog> {
  final _name = TextEditingController();
  final _options = TextEditingController();
  final _range = TextEditingController();
  _Type _type = _types.first;
  bool _several = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _options.dispose();
    _range.dispose();
    super.dispose();
  }

  bool get _isSelect =>
      _type.column == ColumnType.select ||
      _type.column == ColumnType.multiSelect;
  bool get _isLink => _type.column == ColumnType.entity;

  List<String> get _optionList => [
    for (final o in _options.text.split(','))
      if (o.trim().isNotEmpty) o.trim(),
  ];

  bool get _valid =>
      _name.text.trim().isNotEmpty && (!_isSelect || _optionList.isNotEmpty);

  String get _key => fieldKey(_name.text);

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final label = _name.text.trim();
    final range = _range.text.trim();
    final status = await widget.onAdd(
      key: _key,
      type: _type.slot,
      label: label,
      options: _isSelect ? _optionList : const [],
      multiple: _type.column == ColumnType.multiSelect || (_isLink && _several),
      range: _isLink && range.isNotEmpty ? range : null,
    );
    if (!mounted) return;
    final error = switch (status) {
      AddFieldStatus.exists => 'This field already exists',
      AddFieldStatus.conflict => 'A field named $_key exists with another type',
      AddFieldStatus.invalidKey =>
        'This name is kept for passwords and keys. Choose another one.',
      _ => null,
    };
    if (error != null) {
      setState(() {
        _busy = false;
        _error = error;
      });
      return;
    }
    Navigator.of(context).pop();
    if (widget.host.mounted) {
      ScaffoldMessenger.of(widget.host).clearSnackBars();
      showSnack(
        widget.host,
        status == AddFieldStatus.added
            ? 'Added field $label'
            : 'Could not save the field.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('Add field'),
      content: SingleChildScrollView(
        // The floating label rises above the first field; the scroll area
        // would clip it without this room.
        padding: const EdgeInsets.only(top: kSpace8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              onChanged: (_) => setState(() => _error = null),
              decoration: InputDecoration(
                labelText: 'Name',
                border: kFieldBorder,
                errorText: _error,
                errorMaxLines: 3,
              ),
            ),
            const SizedBox(height: kSpace8),
            for (final t in _types.where(
              (t) => widget.types?.contains(t.column) ?? true,
            ))
              Material(
                color: t == _type
                    ? scheme.secondaryContainer
                    : Colors.transparent,
                borderRadius: kRadiusListTile,
                child: InkWell(
                  borderRadius: kRadiusListTile,
                  onTap: () => setState(() => _type = t),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: kMinTapTarget),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: kSpace12),
                      child: Row(
                        children: [
                          Icon(fieldTypeIcon(t.column)),
                          const SizedBox(width: kSpace12),
                          Text(t.label),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (_isSelect) ...[
              const SizedBox(height: kSpace8),
              TextField(
                controller: _options,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Options (comma separated)',
                  border: kFieldBorder,
                ),
              ),
            ],
            if (_isLink) ...[
              const SizedBox(height: kSpace8),
              if (widget.kinds.isEmpty)
                TextField(
                  controller: _range,
                  decoration: const InputDecoration(
                    labelText: 'Kind of page',
                    border: kFieldBorder,
                  ),
                )
              else
                DropdownMenu<String>(
                  controller: _range,
                  label: const Text('Kind of page'),
                  trailingIcon: const Icon(
                    Icons.arrow_drop_down,
                    semanticLabel: 'Show kinds',
                  ),
                  selectedTrailingIcon: const Icon(
                    Icons.arrow_drop_up,
                    semanticLabel: 'Hide kinds',
                  ),
                  expandedInsets: EdgeInsets.zero,
                  menuHeight: 240,
                  enableFilter: true,
                  requestFocusOnTap: true,
                  inputDecorationTheme: const InputDecorationTheme(
                    border: kFieldBorder,
                  ),
                  dropdownMenuEntries: [
                    for (final kind in widget.kinds.toList()..sort())
                      DropdownMenuEntry(value: kind, label: kind),
                  ],
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Several'),
                value: _several,
                onChanged: (v) => setState(() => _several = v),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _valid && !_busy ? _submit : null,
          child: const Text('Add'),
        ),
      ],
    );
  }
}
