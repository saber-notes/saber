import 'dart:typed_data';

enum NoteStorageTier {
  r2,
  r2AndDrive,
  drive,
  deleted;

  static NoteStorageTier fromJson(String value) => switch (value) {
    'r2' => NoteStorageTier.r2,
    'r2_and_drive' => NoteStorageTier.r2AndDrive,
    'drive' => NoteStorageTier.drive,
    'deleted' => NoteStorageTier.deleted,
    _ => throw FormatException('Unknown storageTier: $value'),
  };
}

enum SyncChangeType {
  upsert,
  rename,
  delete;

  static SyncChangeType fromJson(String value) => switch (value) {
    'upsert' => SyncChangeType.upsert,
    'rename' => SyncChangeType.rename,
    'delete' => SyncChangeType.delete,
    _ => throw FormatException('Unknown changeType: $value'),
  };
}

class SyncNoteMeta {
  const SyncNoteMeta({
    required this.noteId,
    required this.path,
    required this.version,
    required this.storageTier,
    this.driveFileId,
    this.driveArchivedAt,
    this.updatedByDevice,
    required this.updatedAt,
    this.deletedAt,
  });

  final String noteId;
  final String path;
  final int version;
  final NoteStorageTier storageTier;
  final String? driveFileId;
  final int? driveArchivedAt;
  final String? updatedByDevice;
  final int updatedAt;
  final int? deletedAt;

  bool get isDeleted => deletedAt != null || storageTier == NoteStorageTier.deleted;

  factory SyncNoteMeta.fromJson(Map<String, dynamic> json) => SyncNoteMeta(
    noteId: json['noteId'] as String,
    path: json['path'] as String,
    version: (json['version'] as num).toInt(),
    storageTier: NoteStorageTier.fromJson(json['storageTier'] as String),
    driveFileId: json['driveFileId'] as String?,
    driveArchivedAt: (json['driveArchivedAt'] as num?)?.toInt(),
    updatedByDevice: json['updatedByDevice'] as String?,
    updatedAt: (json['updatedAt'] as num).toInt(),
    deletedAt: (json['deletedAt'] as num?)?.toInt(),
  );
}

class SyncAssetMeta {
  const SyncAssetMeta({
    required this.assetKey,
    required this.sizeBytes,
    required this.sha256,
    required this.updatedAt,
  });

  final String assetKey;
  final int sizeBytes;
  final String sha256;
  final int updatedAt;

  factory SyncAssetMeta.fromJson(Map<String, dynamic> json) => SyncAssetMeta(
    assetKey: json['assetKey'] as String,
    sizeBytes: (json['sizeBytes'] as num).toInt(),
    sha256: json['sha256'] as String,
    updatedAt: (json['updatedAt'] as num).toInt(),
  );
}

class SyncStrokeTombstone {
  const SyncStrokeTombstone({
    required this.strokeId,
    this.deviceId,
    required this.deletedAt,
  });

  final String strokeId;
  final String? deviceId;
  final int deletedAt;

  factory SyncStrokeTombstone.fromJson(Map<String, dynamic> json) =>
      SyncStrokeTombstone(
        strokeId: json['strokeId'] as String,
        deviceId: json['deviceId'] as String?,
        deletedAt: (json['deletedAt'] as num).toInt(),
      );
}

class SyncNoteDetail {
  const SyncNoteDetail({
    required this.note,
    required this.assets,
    required this.tombstones,
  });

  final SyncNoteMeta note;
  final List<SyncAssetMeta> assets;
  final List<SyncStrokeTombstone> tombstones;

  factory SyncNoteDetail.fromJson(Map<String, dynamic> json) => SyncNoteDetail(
    note: SyncNoteMeta.fromJson(json['note'] as Map<String, dynamic>),
    assets: (json['assets'] as List<dynamic>)
        .map((e) => SyncAssetMeta.fromJson(e as Map<String, dynamic>))
        .toList(growable: false),
    tombstones: (json['tombstones'] as List<dynamic>)
        .map((e) => SyncStrokeTombstone.fromJson(e as Map<String, dynamic>))
        .toList(growable: false),
  );
}

class SyncChangeEntry {
  const SyncChangeEntry({
    required this.cursor,
    required this.noteId,
    required this.changeType,
    required this.version,
    this.deviceId,
    required this.createdAt,
    required this.path,
    required this.storageTier,
    this.deletedAt,
  });

  final int cursor;
  final String noteId;
  final SyncChangeType changeType;
  final int version;
  final String? deviceId;
  final int createdAt;
  final String path;
  final NoteStorageTier storageTier;
  final int? deletedAt;

  factory SyncChangeEntry.fromJson(Map<String, dynamic> json) => SyncChangeEntry(
    cursor: (json['cursor'] as num).toInt(),
    noteId: json['noteId'] as String,
    changeType: SyncChangeType.fromJson(json['changeType'] as String),
    version: (json['version'] as num).toInt(),
    deviceId: json['deviceId'] as String?,
    createdAt: (json['createdAt'] as num).toInt(),
    path: json['path'] as String,
    storageTier: NoteStorageTier.fromJson(json['storageTier'] as String),
    deletedAt: (json['deletedAt'] as num?)?.toInt(),
  );
}

class SyncChangesPage {
  const SyncChangesPage({
    required this.changes,
    required this.nextCursor,
    required this.hasMore,
  });

  final List<SyncChangeEntry> changes;
  final int nextCursor;
  final bool hasMore;

  factory SyncChangesPage.fromJson(Map<String, dynamic> json) => SyncChangesPage(
    changes: (json['changes'] as List<dynamic>)
        .map((e) => SyncChangeEntry.fromJson(e as Map<String, dynamic>))
        .toList(growable: false),
    nextCursor: (json['nextCursor'] as num).toInt(),
    hasMore: json['hasMore'] as bool,
  );
}

class DownloadedAsset {
  const DownloadedAsset({
    required this.bytes,
    required this.sha256,
  });

  final Uint8List bytes;
  final String? sha256;
}

class WorkersSyncException implements Exception {
  const WorkersSyncException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  @override
  String toString() => 'WorkersSyncException($statusCode): $message';
}

class WorkersSyncConflictException extends WorkersSyncException {
  const WorkersSyncConflictException({
    required String message,
    this.current,
    this.conflictNoteId,
  }) : super(409, message);

  final SyncNoteMeta? current;
  final String? conflictNoteId;
}
