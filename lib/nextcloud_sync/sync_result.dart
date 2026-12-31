part of '../nextcloud_sync.dart';

enum SyncAction {
  upload,
  download,
  rename,
  deleteLocal,
  deleteRemote,
  skip,
  conflict,
}

class SyncResult {
  const SyncResult({
    required this.trigger,
    required this.uploaded,
    required this.downloaded,
    required this.skipped,
    required this.conflicts,
    required this.remoteCount,
    int? uploadedContent,
    int? downloadedContent,
    this.downloadedReadingState = false,
    this.localContentChanged = false,
    this.repaired = 0,
    this.renamed = 0,
    this.deletedLocal = 0,
    this.deletedRemote = 0,
    this.skippedPaths = const [],
    this.settled = const [],
  }) : uploadedContent = uploadedContent ?? uploaded,
       downloadedContent = downloadedContent ?? downloaded;

  final String trigger;
  final int uploaded;

  /// The subset of [uploaded] that was real vault content — every upload that
  /// was not one of this device's own bookkeeping files. See
  /// [isDeviceScopedVaultPath].
  final int uploadedContent;
  final int downloaded;

  /// The subset of [downloaded] that was real vault content. A peer's reading
  /// file or index donor arriving says nothing about the vault's content.
  final int downloadedContent;

  /// A peer's `_system/reading/<device>.json` arrived, so cross-device reading
  /// progress needs reloading — on its own, without a rescan.
  final bool downloadedReadingState;
  final int skipped;
  final int conflicts;
  final int remoteCount;
  final int repaired;
  final int renamed;
  final int deletedLocal;
  final int deletedRemote;
  final List<String> skippedPaths;

  /// Pages where one of two copies was kept without a question.
  final List<SettledPage> settled;

  /// Local content written, deleted or renamed by sync, including repairs.
  final bool localContentChanged;

  /// Uploads change no local bytes. Editor saves track their own index revision.
  bool get requiresIndexRefresh =>
      localContentChanged || downloadedContent > 0 || deletedLocal > 0;

  @override
  String toString() =>
      'Sync($trigger): ↑$uploaded ↓$downloaded ↪$renamed =$skipped !$conflicts, remote $remoteCount';
}

class SyncCursor {
  const SyncCursor({
    this.remoteConfirmed = true,
    this.localMillis,
    this.recordedAt,
    this.localSize,
    this.remoteMillis,
    this.localSha256,
    this.uploadedSha256,
    this.remoteEtag,
  });

  // A PUT receipt alone cannot prove deletion after an origin rollback.
  final bool remoteConfirmed;
  final int? localMillis;
  final int? recordedAt;
  final int? localSize;
  final int? remoteMillis;
  final String? localSha256;
  final String? uploadedSha256;
  final String? remoteEtag;

  factory SyncCursor.fromJson(Map<String, Object?> json) => SyncCursor(
    remoteConfirmed: json['remoteConfirmed'] as bool? ?? true,
    recordedAt: (json['recordedAt'] as num?)?.toInt(),
    localMillis: (json['localMillis'] as num?)?.toInt(),
    localSize: (json['localSize'] as num?)?.toInt(),
    remoteMillis: (json['remoteMillis'] as num?)?.toInt(),
    localSha256: json['localSha256'] as String?,
    uploadedSha256:
        json['uploadedSha256'] as String? ?? json['localSha256'] as String?,
    remoteEtag: json['remoteEtag'] as String?,
  );

  Map<String, Object?> toJson() => {
    if (!remoteConfirmed) 'remoteConfirmed': false,
    if (recordedAt != null) 'recordedAt': recordedAt,
    'localMillis': localMillis,
    if (localSize != null) 'localSize': localSize,
    'remoteMillis': remoteMillis,
    if (localSha256 != null) 'localSha256': localSha256,
    if (uploadedSha256 != null) 'uploadedSha256': uploadedSha256,
    if (remoteEtag != null) 'remoteEtag': remoteEtag,
  };

  @override
  bool operator ==(Object other) =>
      other is SyncCursor &&
      other.remoteConfirmed == remoteConfirmed &&
      other.localMillis == localMillis &&
      other.recordedAt == recordedAt &&
      other.localSize == localSize &&
      other.remoteMillis == remoteMillis &&
      other.localSha256 == localSha256 &&
      other.uploadedSha256 == uploadedSha256 &&
      other.remoteEtag == remoteEtag;

  @override
  int get hashCode => Object.hash(
    remoteConfirmed,
    localMillis,
    recordedAt,
    localSize,
    remoteMillis,
    localSha256,
    uploadedSha256,
    remoteEtag,
  );
}

class SyncDecision {
  const SyncDecision({
    required this.path,
    required this.action,
    required this.reason,
    this.localMillis,
    this.remoteMillis,
    this.leftDifferent = false,
  });

  final String path;
  final SyncAction action;
  final String reason;

  /// The two sides still have different texts. What a person who only reads the
  /// vault changed stays here on purpose and is not in it.
  final bool leftDifferent;
  final int? localMillis;
  final int? remoteMillis;

  Map<String, Object?> toJson() => {
    'path': path,
    'action': action.name,
    'reason': reason,
    'localMillis': localMillis,
    'remoteMillis': remoteMillis,
  };
}
