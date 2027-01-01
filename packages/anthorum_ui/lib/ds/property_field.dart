// Surface: design system
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart' show detailDate, isDateName;
import 'package:anthorum_core/table.dart';
import 'package:anthorum_ui/ds/day_picker.dart';

import 'app_icons.dart';
import 'constants.dart';
import 'guarded.dart';
import '../date_format.dart';
import 'app_search_field.dart';
import 'field_type_icons.dart';
import 'property_pill.dart';
import 'snack.dart';

// No frame: design-system component (lib/ds), opens a picker dialog
/// A typed editor row for displaying and editing one table property.
class PropertyField extends StatefulWidget {
  const PropertyField({
    super.key,
    required this.column,
    required this.value,
    this.onChanged,
    this.onTyping,
    this.readOnly = false,
    this.lockedReason,
    this.interactive = true,
    this.showLock = true,
    this.stacked = false,
    this.onOpen,
    this.columnValues,
    this.onCopy,
    this.onPickLink,
    this.onListChanged,
    this.fixedLinks = const {},
    this.detail = false,
    this.lines,
    this.onOpenValue,
  });

  /// A row of a page's details: a copy button at the right, several values one
  /// under the other, and a date in any spelling shown as a date.
  final bool detail;

  /// The separate values of [value], when the note holds several.
  final List<String>? lines;

  /// Opens one value of a detail row: an address or a link.
  final ValueChanged<String>? onOpenValue;

  final TableColumn column;
  final String value;
  final ValueChanged<String>? onChanged;

  /// Called at each keystroke with the text so far, and with null when the
  /// field is left; [onChanged] follows then if the text is another one.
  final ValueChanged<String?>? onTyping;
  final bool readOnly;
  final String? lockedReason;
  final bool interactive;

  /// False when a parent already shows one lock, as a locked record card does.
  final bool showLock;

  /// Puts the value on its own line under the label (Board cards).
  final bool stacked;
  final VoidCallback? onOpen;
  final Iterable<String>? columnValues;

  /// Makes a value that cannot be edited tappable; called with that value.
  final void Function(String value)? onCopy;

  /// Asks the user for one note to link (a link field's "+ add"). When null,
  /// a link field cannot be edited.
  final Future<({String id, String title})?> Function()? onPickLink;

  /// Called instead of [onChanged] for links and for several values, also
  /// with what the field showed before: the note can hold more by now.
  final void Function(String before, String after)? onListChanged;

  /// Link targets that cannot be removed here (shown without a remove control).
  final Set<String> fixedLinks;

  @override
  State<PropertyField> createState() => _PropertyFieldState();
}

/// An empty field that cannot be edited (machine-owned, locked, or a link to
/// other records) has nothing to show or to add.
bool hidesEmptyField(
  TableColumn column,
  String value, {
  required bool readOnly,
}) => value.trim().isEmpty && (readOnly || column.type == ColumnType.entity);

/// The spelling a checkbox column already uses for [checked], else `Yes`/`No`.
String _spelling(Iterable<String> values, bool checked) {
  final candidates = checked ? ['yes', 'true'] : ['no', 'false'];
  for (final v in values) {
    if (candidates.contains(v.toLowerCase())) return v;
  }
  final usesBool = values.any(
    (v) => ['true', 'false'].contains(v.toLowerCase()),
  );
  return usesBool ? (checked ? 'true' : 'false') : (checked ? 'Yes' : 'No');
}

/// The checkbox value after switching to [on]: the column's own spelling when
/// [columnValues] is known, else the spelling of [current].
String toggledCheckbox(
  String current,
  bool on, {
  Iterable<String>? columnValues,
}) {
  if (columnValues != null) return _spelling(columnValues, on);
  final pair = switch (current) {
    'yes' || 'no' => ('yes', 'no'),
    'Yes' || 'No' => ('Yes', 'No'),
    _ => ('true', 'false'),
  };
  return on ? pair.$1 : pair.$2;
}

Future<String?> _askNewValue(BuildContext context) {
  var value = '';
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('New value'),
      content: Semantics(
        label: 'New value',
        child: TextField(
          autofocus: true,
          decoration: const InputDecoration(border: kFieldBorder),
          onChanged: (text) => value = text,
          onSubmitted: (text) => Navigator.pop(context, text.trim()),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, value.trim()),
          child: const Text('Add'),
        ),
      ],
    ),
  );
}

Future<String?> _findValue(BuildContext context, List<String> options) {
  var find = '';
  // No frame: the list of a choice in PropertyField, a design-system component
  return showDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final found = valuesFound(options, find);
        return AlertDialog(
          title: const Text('Find a value'),
          content: SizedBox(
            width: 400,
            height: 400,
            child: Column(
              children: [
                AppSearchField(
                  hintText: 'Find a value',
                  autofocus: true,
                  onChanged: (text) => setState(() => find = text),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: found.length,
                    itemBuilder: (context, i) => ListTile(
                      title: Text(found[i]),
                      onTap: () => Navigator.pop(context, found[i]),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
          ],
        );
      },
    ),
  );
}

/// How many values a choice shows at once. A field can have thousands (every other name of every note).
const kMostValues = 40;

/// The values of [options] that contain [find], ignoring case.
List<String> valuesFound(Iterable<String> options, String find) {
  final text = find.trim().toLowerCase();
  return [
    for (final option in options)
      if (option.toLowerCase().contains(text)) option,
  ];
}

/// The select menu (options, then "New value…") at [position]; the chosen
/// option, or null when nothing was chosen.
Future<String?> pickSelectOption(
  BuildContext context,
  TableColumn column,
  RelativeRect position,
) async {
  // Every item of a menu is built at once: values past the first ones are
  // under "Find…".
  final shown = math.min(column.options.length, kMostValues);
  final choice = await showMenu<int>(
    context: context,
    position: position,
    items: [
      for (var i = 0; i < shown; i++)
        PopupMenuItem(value: i, child: Text(column.options[i])),
      if (shown < column.options.length)
        PopupMenuItem(
          value: -1,
          child: Text('Find… (${column.options.length - shown} more)'),
        ),
      PopupMenuItem(
        value: column.options.length,
        child: const Text('New value…'),
      ),
    ],
  );
  if (choice == null || !context.mounted) return null;
  final value = choice == -1
      ? await _findValue(context, column.options)
      : choice == column.options.length
      ? await _askNewValue(context)
      : column.options[choice];
  return value == null || value.isEmpty ? null : value;
}

/// The field value after [picked]: a multi-select toggles it in [current].
String selectedValue(TableColumn column, String current, String picked) {
  if (column.type != ColumnType.multiSelect) return picked;
  final selected = splitMultiSelect(current);
  if (selected.contains(picked)) {
    selected.remove(picked);
  } else {
    selected.add(picked);
  }
  return joinMultiSelect(selected);
}

/// The date picker; the picked date written like [columnValues] (ISO when
/// they are unknown), or null when cancelled.
Future<String?> pickDateValue(
  BuildContext context,
  String current, {
  Iterable<String>? columnValues,
}) async {
  final date = await pickDay(
    context,
    initialDate:
        detailDate(current) ?? parseTableDate(current) ?? DateTime.now(),
    firstDate: DateTime(1),
    lastDate: DateTime(9999),
  );
  if (date == null) return null;
  return columnValues == null
      ? date.toIso8601String().substring(0, 10)
      : formatTableDate(date, columnValues.toList());
}

class _PropertyFieldState extends State<PropertyField> {
  late String _value = widget.value;
  final _controller = TextEditingController();
  final _focus = FocusNode();
  final _valueKey = GlobalKey();
  bool _editing = false;

  /// The text the open field started from: leaving it unchanged writes nothing.
  String _opened = '';

  bool get _editable =>
      !widget.readOnly &&
      widget.interactive &&
      widget.onChanged != null &&
      widget.column.type != ColumnType.entity;

  bool get _linkEditable =>
      !widget.readOnly &&
      widget.lockedReason == null &&
      widget.interactive &&
      widget.onChanged != null &&
      widget.onPickLink != null &&
      widget.column.type == ColumnType.entity;

  /// [value] as a detail row shows it.
  String _shown(String value) {
    final date = switch (widget.column.type) {
      ColumnType.date => detailDate(value) ?? parseTableDate(value),
      // `1.2.2024` can be a version: only a date's name makes it a date.
      ColumnType.text || ColumnType.multiSelect
          when isDateName(widget.column.name) ||
              value.trim().startsWith(RegExp(r'\d{4}-')) =>
        detailDate(value),
      _ => null,
    };
    return date == null ? value : dayMonthYear(date);
  }

  /// The values of a detail row, one each.
  List<String> get _values {
    if (widget.column.type == ColumnType.entity) {
      return [for (final l in entityLinks(_value)) l.label ?? l.target];
    }
    final lines = widget.lines;
    // [lines] is older than a value just typed here.
    if (lines != null && _value == widget.value) return lines;
    if (widget.column.type == ColumnType.multiSelect || lines != null) {
      return splitMultiSelect(_value);
    }
    return [_value];
  }

  bool get _several => widget.detail && _values.length > 1;

  /// Several values of a detail that is neither a link nor a choice.
  Widget _lineList(ThemeData theme) {
    final type = widget.column.type;
    final opens = type == ColumnType.email || type == ColumnType.url;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, line) in _values.indexed)
          if ((opens && widget.onOpenValue != null) ||
              (type == ColumnType.date && _editable))
            InkWell(
              onTap: () => type == ColumnType.date
                  ? _pickLine(i)
                  : widget.onOpenValue!(line),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: kMinTapTarget),
                child: Align(
                  alignment: Alignment.centerLeft,
                  heightFactor: 1,
                  child: Text(
                    _shown(line),
                    style: opens
                        ? TextStyle(color: theme.colorScheme.primary)
                        : null,
                  ),
                ),
              ),
            )
          else
            Text(_shown(line)),
      ],
    );
  }

  /// Pills side by side, or one under the other in a detail row.
  Widget _pills(List<Widget> children, {bool centered = false}) => widget.detail
      ? Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: kSpace4,
          children: children,
        )
      : Wrap(
          spacing: kSpace4,
          runSpacing: kSpace4,
          crossAxisAlignment: centered
              ? WrapCrossAlignment.center
              : WrapCrossAlignment.start,
          children: children,
        );

  Future<void> _pickLink() async {
    final picked = await widget.onPickLink!();
    if (!mounted || picked == null || !_linkEditable) return;
    _change(linkAdded(_value, widget.column, picked.id, picked.title));
  }

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(PropertyField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value || widget.column != oldWidget.column) {
      _value = widget.value;
      // The value changed elsewhere (sync) while the field is open and nothing
      // was typed yet: show the new one instead of writing the old one back.
      if (_editing && _controller.text == _opened) {
        _controller.text = _opened = _value;
        widget.onTyping?.call(null);
      }
    }
    if (!_editable) _editing = false;
  }

  @override
  void dispose() {
    // Closed while typing: a removed field hears of no lost focus. Only a detail
    // of a page is saved by itself; a card or a sheet asks or has a Save.
    final value = _controller.text;
    if (widget.detail &&
        _editing &&
        _editable &&
        value != _opened &&
        value != _value) {
      final changed = widget.onChanged!;
      WidgetsBinding.instance.addPostFrameCallback((_) => changed(value));
    }
    _focus.removeListener(_onFocusChange);
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onFocusChange() {
    if (_focus.hasFocus || !_editing) return;
    // Emptied to paste something from another app: only leaving the field here
    // takes the value away.
    final state = WidgetsBinding.instance.lifecycleState;
    if (_controller.text.trim().isEmpty &&
        state != null &&
        state != AppLifecycleState.resumed) {
      return;
    }
    _commitText();
  }

  void _change(String value) {
    if (value == _value) return;
    final before = _value;
    setState(() => _value = value);
    final onList = widget.onListChanged;
    final type = widget.column.type;
    if (onList != null &&
        (type == ColumnType.entity || type == ColumnType.multiSelect)) {
      onList(before, value);
    } else {
      widget.onChanged?.call(value);
    }
  }

  void _commitText() {
    if (!_editing) return;
    final value = _controller.text;
    setState(() => _editing = false);
    widget.onTyping?.call(null);
    if (value != _opened) _change(value);
  }

  Future<void> _selectValue() async {
    // The menu opens at the value, not over the field names at the left edge.
    final box =
        (_valueKey.currentContext ?? context).findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final position = RelativeRect.fromRect(
      Rect.fromPoints(
        box.localToGlobal(Offset.zero, ancestor: overlay),
        box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
      ),
      Offset.zero & overlay.size,
    );
    final value = await pickSelectOption(context, widget.column, position);
    if (!mounted || value == null || !_editable) return;
    _change(selectedValue(widget.column, _value, value));
  }

  /// Picks another date for one of several; the others stay.
  Future<void> _pickLine(int index) async {
    final before = _values[index];
    final picked = await pickDateValue(
      context,
      before,
      columnValues: widget.columnValues,
    );
    if (!mounted || picked == null || !_editable) return;
    final values = [..._values];
    // A sync can have put another date in this place meanwhile.
    if (index >= values.length || values[index] != before) {
      showSnack(
        context,
        'The value changed meanwhile, so your date was not saved.',
      );
      return;
    }
    values[index] = picked;
    _change(joinMultiSelect(values));
  }

  Future<void> _activate() async {
    switch (widget.column.type) {
      // One picker can't hold several dates: they are edited as text.
      case ColumnType.date when splitMultiSelect(_value).length < 2:
        final text = await pickDateValue(
          context,
          _value,
          columnValues: widget.columnValues,
        );
        if (mounted && text != null && _editable) _change(text);
      case ColumnType.date:
      case ColumnType.text:
      case ColumnType.number:
      case ColumnType.email:
      case ColumnType.url:
      case ColumnType.relation:
        _controller.text = _opened = _value;
        setState(() => _editing = true);
        // autofocus does nothing while another field holds the focus (W58.L1).
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _editing) _focus.requestFocus();
        });
      case ColumnType.select:
      case ColumnType.multiSelect:
        await _selectValue();
      case ColumnType.checkbox:
      case ColumnType.entity:
        break;
    }
  }

  Widget _valueWidget(ThemeData theme) {
    final type = widget.column.type;
    if (_editing) {
      return TextField(
        key: const Key('property-edit'),
        controller: _controller,
        focusNode: _focus,
        autofocus: true,
        keyboardType: switch (type) {
          ColumnType.number => const TextInputType.numberWithOptions(
            decimal: true,
            signed: true,
          ),
          ColumnType.email => TextInputType.emailAddress,
          ColumnType.url => TextInputType.url,
          _ => TextInputType.text,
        },
        // A field of one line would glue the lines of its text together.
        maxLines: _opened.contains('\n') ? null : 1,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(
          border: kFieldBorder,
          labelText: widget.column.title,
        ),
        onChanged: widget.onTyping,
        onSubmitted: (_) => _commitText(),
      );
    }
    if (type == ColumnType.checkbox) {
      final lower = _value.toLowerCase();
      final checked = lower == 'true' || lower == 'yes';
      return Align(
        alignment: Alignment.centerLeft,
        child: Checkbox(
          semanticLabel: widget.column.title,
          value: checked,
          onChanged: !_editable
              ? null
              : (next) => _change(
                  toggledCheckbox(
                    _value,
                    next == true,
                    columnValues: widget.columnValues,
                  ),
                ),
        ),
      );
    }
    if (_linkEditable) {
      return _pills(centered: true, [
        for (final link in entityLinks(_value))
          if (widget.fixedLinks.contains(link.target))
            PropertyPill(
              link.label ?? link.target,
              leading: isOltTarget(link.target) ? AppIcons.lab : null,
            )
          else
            _RemovablePill(
              link.label ?? link.target,
              leading: isOltTarget(link.target) ? AppIcons.lab : null,
              onRemove: () => _change(linkRemoved(_value, link.target)),
              removeKey: Key('link-remove-${link.target}'),
            ),
        InkWell(
          key: Key('link-add-${widget.column.name}'),
          onTap: _pickLink,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: kMinTapTarget,
              minHeight: kMinTapTarget,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              widthFactor: 1,
              child: Text(
                '+ add',
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          ),
        ),
      ]);
    }
    if (_several &&
        type != ColumnType.entity &&
        type != ColumnType.multiSelect) {
      return _lineList(theme);
    }
    if (_value.isEmpty && !widget.readOnly && type != ColumnType.entity) {
      return Text(
        '+ add',
        key: const Key('property-add'),
        style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
      );
    }
    if (type == ColumnType.select ||
        type == ColumnType.multiSelect ||
        type == ColumnType.entity ||
        type == ColumnType.relation) {
      final values = <({String text, bool olt})>[
        if (type == ColumnType.entity)
          for (final l in entityLinks(_value))
            (text: l.label ?? l.target, olt: isOltTarget(l.target))
        else
          for (final text
              in type == ColumnType.select
                  ? [_value]
                  : splitMultiSelect(_value))
            (text: text, olt: false),
      ];
      return _pills([
        for (final value in values.where((value) => value.text.isNotEmpty))
          PropertyPill(
            widget.detail ? _shown(value.text) : value.text,
            leading: value.olt ? AppIcons.lab : null,
            tone: type == ColumnType.select || type == ColumnType.multiSelect
                ? PropertyPillTone.tertiary
                : PropertyPillTone.neutral,
          ),
      ]);
    }
    return Text(
      widget.detail
          ? _shown(_value)
          : type == ColumnType.date && parseTableDate(_value) != null
          ? dayMonthYear(parseTableDate(_value)!)
          : _value,
      // A feed link can be hundreds of characters; editing shows all of it.
      maxLines: type == ColumnType.url ? 2 : null,
      overflow: type == ColumnType.url ? TextOverflow.ellipsis : null,
      style: type == ColumnType.email || type == ColumnType.url
          ? TextStyle(color: theme.colorScheme.primary)
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget value = _valueWidget(theme);
    if (widget.detail &&
        !_editable &&
        !_several &&
        _value.isNotEmpty &&
        widget.onOpenValue != null &&
        (widget.column.type == ColumnType.email ||
            widget.column.type == ColumnType.url)) {
      value = InkWell(
        onTap: () => widget.onOpenValue!(_value),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: kMinTapTarget),
          child: Align(
            alignment: Alignment.centerLeft,
            heightFactor: 1,
            child: value,
          ),
        ),
      );
    }
    if (!_editable && widget.onCopy != null && _value.isNotEmpty) {
      value = InkWell(
        onTap: () => widget.onCopy!(_value),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: kMinTapTarget),
          child: Align(
            alignment: Alignment.centerLeft,
            heightFactor: 1,
            child: value,
          ),
        ),
      );
    }
    if (_editable &&
        !_editing &&
        widget.column.type != ColumnType.checkbox &&
        // Several dates are tapped one by one.
        !(_several && widget.column.type == ColumnType.date)) {
      value = InkWell(
        onTap: _activate,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: kMinTapTarget),
          child: Align(
            alignment: Alignment.centerLeft,
            heightFactor: 1,
            child: value,
          ),
        ),
      );
    }
    final icon = Icon(
      fieldTypeIcon(
        widget.column.type,
        // Only machine-owned fields and locked records get a lock; Title,
        // Part of and Tags are merely read-only for now.
        locked:
            widget.showLock &&
            widget.readOnly &&
            (widget.column.managed || widget.lockedReason != null),
      ),
      size: kIconSmall,
      color: theme.colorScheme.onSurfaceVariant,
    );
    final openButton =
        widget.onOpen != null &&
            (widget.column.type == ColumnType.url ||
                widget.column.type == ColumnType.email) &&
            _value.isNotEmpty &&
            !_several
        ? IconButton(
            key: Key('property-open-${widget.column.name}'),
            tooltip: 'Open link',
            constraints: const BoxConstraints.tightFor(
              width: kMinTapTarget,
              height: kMinTapTarget,
            ),
            icon: const Icon(AppIcons.link),
            onPressed: widget.onOpen,
          )
        : null;
    final copyButton = widget.detail && !_editing && _value.isNotEmpty
        ? IconButton(
            key: Key('property-copy-${widget.column.name}'),
            tooltip: 'Copy',
            constraints: const BoxConstraints.tightFor(
              width: kMinTapTarget,
              height: kMinTapTarget,
            ),
            iconSize: kIconSmall,
            icon: const Icon(Icons.content_copy),
            onPressed: () => copyText(context, _values.map(_shown).join('\n')),
          )
        : null;
    final labelStyle = theme.textTheme.labelLarge?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontWeight: widget.stacked ? FontWeight.w400 : null,
    );
    Widget row = widget.stacked
        ? Padding(
            padding: const EdgeInsets.symmetric(vertical: kSpace4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    icon,
                    const SizedBox(width: kSpace4),
                    Expanded(
                      child: Text(
                        widget.column.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: labelStyle,
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(key: _valueKey, child: value),
                    ?openButton,
                    ?copyButton,
                  ],
                ),
              ],
            ),
          )
        : ConstrainedBox(
            constraints: const BoxConstraints(minHeight: kMinTapTarget),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: kSpace4),
              child: Row(
                children: [
                  icon,
                  const SizedBox(width: kSpace4),
                  Expanded(
                    flex: 2,
                    child: Text(
                      widget.column.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: labelStyle,
                    ),
                  ),
                  // The buttons are in the value's part: with one or two of
                  // them, the values of all rows begin at one line.
                  Expanded(
                    flex: 3,
                    child: Row(
                      children: [
                        Expanded(key: _valueKey, child: value),
                        ?openButton,
                        ?copyButton,
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
    if (widget.readOnly && widget.lockedReason != null) {
      row = Tooltip(message: widget.lockedReason!, child: row);
    }
    return row;
  }
}

/// A [PropertyPill] with a remove control: a slot a full tap target high holds
/// the compact pill, and the button fills the slot over the pill's right end.
class _RemovablePill extends StatelessWidget {
  /// Creates a removable pill showing [label].
  const _RemovablePill(
    this.label, {
    required this.onRemove,
    this.removeKey,
    this.leading,
  });

  /// Drawn before the label, as on [PropertyPill].
  final IconData? leading;

  /// The text shown inside the pill.
  final String label;

  /// Called when the remove control is tapped.
  final VoidCallback onRemove;

  /// The key of the remove control.
  final Key? removeKey;

  @override
  Widget build(BuildContext context) {
    final reach = (kMinTapTarget - (kIconSmall + kSpace8)) / 2;
    return SizedBox(
      height: kMinTapTarget,
      child: Stack(
        children: [
          Padding(
            padding: EdgeInsets.only(right: reach),
            child: Center(
              widthFactor: 1,
              child: PropertyPill(label, showClose: true, leading: leading),
            ),
          ),
          Positioned(
            top: 0,
            bottom: 0,
            right: 0,
            width: kMinTapTarget,
            child: IconButton(
              key: removeKey,
              tooltip: 'Remove',
              constraints: const BoxConstraints.tightFor(
                width: kMinTapTarget,
                height: kMinTapTarget,
              ),
              iconSize: kIconSmall,
              icon: const SizedBox.shrink(),
              onPressed: onRemove,
            ),
          ),
        ],
      ),
    );
  }
}
