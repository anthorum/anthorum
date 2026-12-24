import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart';

import '../table/content_list.dart';
import '../widgets/date_format.dart';

/// Where the lists of the archive keep their view and how they find words in
/// a page, given by the app around them.
class ScanListHost {
  const ScanListHost({this.prefs, this.onPrefsChanged, this.searchPaths});

  /// Read each time a list opens: a view changed meanwhile counts.
  final Map<String, String> Function()? prefs;
  final void Function(Map<String, String> prefs)? onPrefsChanged;

  /// Notes whose text has the words.
  final Future<Set<String>> Function(String query)? searchPaths;
}

/// A collection and its scans by status.
typedef ScanShelf = (ScanCollection, Map<String, int>, List<ScanRecord>);

const _typeLabels = {
  'loan-form': 'Loan forms',
  'form': 'Forms',
  'paper': 'Any paper',
};

ContentField<T> _read<T>(
  String name,
  String label,
  String Function(T item) read, {
  ColumnType type = ColumnType.text,
  List<String> options = const [],
}) => ContentField(
  TableColumn(
    name,
    type,
    label: label,
    options: options,
    ordered: options.isNotEmpty,
    readOnly: true,
  ),
  read,
);

/// The columns of the list of collections.
List<ContentField<ScanShelf>> scanCollectionFields() {
  ContentField<ScanShelf> count(String key, String label) => _read(
    key,
    label,
    (shelf) => '${shelf.$2[key] ?? 0}',
    type: ColumnType.number,
  );
  return [
    _read('name', 'Name', (shelf) => shelf.$1.name),
    _read(
      'type',
      'Type',
      (shelf) => _typeLabels[shelf.$1.type] ?? '',
      type: ColumnType.select,
      options: _typeLabels.values.toList(),
    ),
    _read(
      'scans',
      'Scans',
      (shelf) => '${shelf.$2.values.fold(0, (a, b) => a + b)}',
      type: ColumnType.number,
    ),
    count('read', 'To check'),
    count('reviewed', 'Reviewed'),
    count('sent', 'Sent'),
  ];
}

/// Short words for where a scan stands, for its chip and its table cell.
String scanStage(ScanRecord record) => record.skip != null
    ? 'Skipped'
    : switch (record.status) {
        ScanStatus.fresh => 'Waiting',
        ScanStatus.read => 'To check',
        ScanStatus.reviewed => 'Reviewed',
        ScanStatus.sent => 'Sent',
      };

const _stages = ['To check', 'Waiting', 'Reviewed', 'Sent', 'Skipped'];

const _loanFields = [
  ScanFormField(key: 'out_on', label: 'Taken on', kind: 'date'),
  ScanFormField(key: 'back_on', label: 'Returned on', kind: 'date'),
  ScanFormField(key: 'student_number', label: 'Student number'),
  ScanFormField(key: 'course', label: 'Course'),
  ScanFormField(key: 'lines', label: 'Items', kind: 'list'),
];

String _cell(Object? value) => switch (value) {
  null => '',
  final List<Object?> items => [
    for (final item in items)
      if (item is Map)
        '${item['qty'] is num ? item['qty'] : 1} × ${item['text'] ?? ''}'
      else if ('$item'.trim().isNotEmpty)
        '$item'.trim(),
  ].join(', '),
  _ => '$value'.trim(),
};

/// The columns of a collection: what every scan has, then the fields of its
/// form. They are changed where a scan is checked, beside its picture.
List<ContentField<ScanRecord>> scanFields(
  ScanCollection collection,
  List<ScanRecord> scans, {
  required String Function(ScanRecord record) titleOf,
}) => [
  _read('name', 'Name', titleOf),
  _read(
    'status',
    'Status',
    // The empty form of the collection is never checked.
    (scan) => scan.id == collection.template ? '' : scanStage(scan),
    type: ColumnType.select,
    options: _stages,
  ),
  _read(
    'scanned',
    'Scanned',
    (scan) => isoDay(scan.created),
    type: ColumnType.date,
  ),
  _read(
    'month',
    'Month',
    (scan) => monthYear(scan.created),
    type: ColumnType.select,
    // Newest first, as the scans come.
    options: {for (final scan in scans) monthYear(scan.created)}.toList(),
  ),
  // `f_`: a form may have a field called `status` or `month`.
  for (final field
      in collection.readsLoanForms ? _loanFields : collection.fields)
    _read(
      'f_${field.key}',
      field.label,
      (scan) => _cell(scan.fields[field.key]),
      type: switch (field.kind) {
        'date' => ColumnType.date,
        'number' => ColumnType.number,
        _ => ColumnType.text,
      },
    ),
  _read('source', 'Source', (scan) => scan.source ?? ''),
  _read('skip', 'Why skipped', (scan) => scan.skip ?? ''),
];
