import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:anthorum_ui/widgets/view_state_file.dart';

/// What this device shows collapsed (images by asset path; later list
/// subtrees). View state only: it never touches note source and never syncs.
class FoldStore extends ChangeNotifier {
  FoldStore._(this._file, this._keys);

  // ponytail: one app-wide store set at startup; null (tests, before load)
  // means nothing is folded and no fold controls show. Widgets listen to
  // [current] so pictures built before the load pick the store up.
  static final current = ValueNotifier<FoldStore?>(null);
  static FoldStore? get instance => current.value;
  static set instance(FoldStore? store) => current.value = store;

  static Future<FoldStore> open(File file) async {
    final kept = ViewStateFile(file);
    final keys = await kept.read();
    return FoldStore._(kept, {if (keys is List) ...keys.whereType<String>()});
  }

  final ViewStateFile _file;
  final Set<String> _keys;

  bool isFolded(String key) => _keys.contains(key);

  Future<void> toggle(String key) {
    if (!_keys.remove(key)) _keys.add(key);
    notifyListeners();
    return _file.write(
      _keys.toList(),
      merge: (kept) {
        // Folded before: this run did not know them.
        if (kept is List) _keys.addAll(kept.whereType<String>());
        notifyListeners();
        return _keys.toList();
      },
    );
  }
}
