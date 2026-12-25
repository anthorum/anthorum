import 'dart:async';

import '../vault.dart';
import 'table_entry.dart';

/// The row counts on the chips of data tables. A count is read again when its
/// table closes and when the vault's files changed; another vault never sees
/// the count of a table on the same path.
class CsvRowCounts {
  CsvRowCounts(this._onChanged);

  /// A count is known or changed.
  final void Function() _onChanged;

  Vault? _vault;
  final _counts = <String, int?>{};
  final _readAt = <String, int>{};

  /// The rows of the table at [path] in [vault], null until they are read.
  /// [revision] grows when the files of the vault changed.
  int? of(Vault? vault, String path, int revision) {
    if (!identical(vault, _vault)) {
      _vault = vault;
      _counts.clear();
      _readAt.clear();
    }
    if (_readAt[path] != revision) {
      _readAt[path] = revision;
      refresh(path);
    }
    return _counts[path];
  }

  /// Reads the count of [path] again.
  void refresh(String path) {
    final opened = _vault;
    if (opened == null) return;
    unawaited(
      csvRowCount(opened.storage, path).then((count) {
        if (!identical(_vault, opened) || _counts[path] == count) return;
        _counts[path] = count;
        _onChanged();
      }),
    );
  }
}
