import 'dart:convert';
import 'dart:io';
import 'dart:math';

enum PendingSyncOpType {
  upsert,
  rename,
  delete;

  static PendingSyncOpType fromJson(String value) => switch (value) {
    'upsert' => PendingSyncOpType.upsert,
    'rename' => PendingSyncOpType.rename,
    'delete' => PendingSyncOpType.delete,
    _ => throw FormatException('Unknown PendingSyncOpType: $value'),
  };
}

class NoteSyncMapping {
  const NoteSyncMapping({
    required this.noteId,
    required this.path,
    this.lastSyncedVersion = 0,
    this.lastSyncedAtMs,
  });

  final String noteId;
  final String path;
  final int lastSyncedVersion;
  final int? lastSyncedAtMs;

  NoteSyncMapping copyWith({
    String? path,
    int? lastSyncedVersion,
    int? lastSyncedAtMs,
  }) => NoteSyncMapping(
    noteId: noteId,
    path: path ?? this.path,
    lastSyncedVersion: lastSyncedVersion ?? this.lastSyncedVersion,
    lastSyncedAtMs: lastSyncedAtMs ?? this.lastSyncedAtMs,
  );

  Map<String, dynamic> toJson() => {
    'noteId': noteId,
    'path': path,
    'lastSyncedVersion': lastSyncedVersion,
    if (lastSyncedAtMs != null) 'lastSyncedAtMs': lastSyncedAtMs,
  };

  factory NoteSyncMapping.fromJson(Map<String, dynamic> json) =>
      NoteSyncMapping(
        noteId: json['noteId'] as String,
        path: json['path'] as String,
        lastSyncedVersion: (json['lastSyncedVersion'] as num?)?.toInt() ?? 0,
        lastSyncedAtMs: (json['lastSyncedAtMs'] as num?)?.toInt(),
      );
}

class PendingSyncOp {
  const PendingSyncOp({
    required this.opId,
    required this.type,
    required this.noteId,
    required this.path,
    this.baseVersion,
    this.deletedStrokeIds = const [],
    required this.createdAtMs,
    this.attempts = 0,
    this.lastError,
  });

  final String opId;
  final PendingSyncOpType type;
  final String noteId;
  final String path;
  final int? baseVersion;
  final List<String> deletedStrokeIds;
  final int createdAtMs;
  final int attempts;
  final String? lastError;

  PendingSyncOp copyWith({
    PendingSyncOpType? type,
    String? path,
    int? baseVersion,
    List<String>? deletedStrokeIds,
    int? attempts,
    String? lastError,
  }) => PendingSyncOp(
    opId: opId,
    type: type ?? this.type,
    noteId: noteId,
    path: path ?? this.path,
    baseVersion: baseVersion ?? this.baseVersion,
    deletedStrokeIds: deletedStrokeIds ?? this.deletedStrokeIds,
    createdAtMs: createdAtMs,
    attempts: attempts ?? this.attempts,
    lastError: lastError ?? this.lastError,
  );

  Map<String, dynamic> toJson() => {
    'opId': opId,
    'type': type.name,
    'noteId': noteId,
    'path': path,
    if (baseVersion != null) 'baseVersion': baseVersion,
    if (deletedStrokeIds.isNotEmpty) 'deletedStrokeIds': deletedStrokeIds,
    'createdAtMs': createdAtMs,
    'attempts': attempts,
    if (lastError != null) 'lastError': lastError,
  };

  factory PendingSyncOp.fromJson(Map<String, dynamic> json) => PendingSyncOp(
    opId: json['opId'] as String,
    type: PendingSyncOpType.fromJson(json['type'] as String),
    noteId: json['noteId'] as String,
    path: json['path'] as String,
    baseVersion: (json['baseVersion'] as num?)?.toInt(),
    deletedStrokeIds:
        (json['deletedStrokeIds'] as List<dynamic>?)
            ?.whereType<String>()
            .toList(growable: false) ??
        const [],
    createdAtMs: (json['createdAtMs'] as num).toInt(),
    attempts: (json['attempts'] as num?)?.toInt() ?? 0,
    lastError: json['lastError'] as String?,
  );
}

/// Persisted local state for workers sync:
/// - `noteId <-> path` mapping (immutable note IDs)
/// - global `lastCursor` for `GET /changes?since=<cursor>`
/// - offline pending queue with coalescing per `noteId`
/// - UI status fields (`lastSyncAtMs`, `lastError`, `pendingCount`)
class WorkersSyncState {
  WorkersSyncState({
    this.lastCursor = 0,
    this.lastSyncAtMs,
    this.lastError,
    Map<String, NoteSyncMapping>? mappings,
    List<PendingSyncOp>? queue,
  }) : _mappings = mappings ?? <String, NoteSyncMapping>{},
       _queue = queue ?? <PendingSyncOp>[];

  static final _secureRandom = Random.secure();

  int lastCursor;
  int? lastSyncAtMs;
  String? lastError;

  final Map<String, NoteSyncMapping> _mappings;
  final List<PendingSyncOp> _queue;

  Map<String, NoteSyncMapping> get mappings => Map.unmodifiable(_mappings);
  List<PendingSyncOp> get queue => List.unmodifiable(_queue);
  int get pendingCount => _queue.length;

  /// Generates a random RFC 4122 v4 UUID without extra package dependencies.
  static String generateUuidV4() {
    final bytes = List<int>.generate(16, (_) => _secureRandom.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int b) => b.toRadixString(16).padLeft(2, '0');
    final h = bytes.map(hex).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-'
        '${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  NoteSyncMapping? findByNoteId(String noteId) => _mappings[noteId];

  NoteSyncMapping? findByPath(String path) {
    for (final entry in _mappings.values) {
      if (entry.path == path) return entry;
    }
    return null;
  }

  /// Returns existing `noteId` for [path], or creates and records a new UUIDv4.
  NoteSyncMapping getOrCreateMapping(String path) {
    final existing = findByPath(path);
    if (existing != null) return existing;

    final created = NoteSyncMapping(noteId: generateUuidV4(), path: path);
    _mappings[created.noteId] = created;
    return created;
  }

  /// Records a mapping received from the server (e.g. via `GET /changes`).
  void upsertRemoteMapping({
    required String noteId,
    required String path,
    required int version,
    int? syncedAtMs,
  }) {
    _mappings[noteId] = NoteSyncMapping(
      noteId: noteId,
      path: path,
      lastSyncedVersion: version,
      lastSyncedAtMs: syncedAtMs ?? DateTime.now().millisecondsSinceEpoch,
    );
  }

  void removeMapping(String noteId) {
    _mappings.remove(noteId);
  }

  /// Enqueues an upsert for [path], coalescing with any pending upsert/rename
  /// for the same `noteId` so offline edits do not bloat the queue.
  PendingSyncOp enqueueUpsert({
    required String path,
    List<String> deletedStrokeIds = const [],
    int? nowMs,
  }) {
    final mapping = getOrCreateMapping(path);
    final ts = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final idx = _queue.indexWhere((op) => op.noteId == mapping.noteId);

    if (idx != -1 && _queue[idx].type != PendingSyncOpType.delete) {
      final prev = _queue[idx];
      final mergedDeletes = <String>{
        ...prev.deletedStrokeIds,
        ...deletedStrokeIds,
      }.toList(growable: false);
      final updated = prev.copyWith(
        path: path,
        deletedStrokeIds: mergedDeletes,
      );
      _queue[idx] = updated;
      return updated;
    }

    final op = PendingSyncOp(
      opId: generateUuidV4(),
      type: PendingSyncOpType.upsert,
      noteId: mapping.noteId,
      path: path,
      baseVersion: mapping.lastSyncedVersion > 0
          ? mapping.lastSyncedVersion
          : null,
      deletedStrokeIds: deletedStrokeIds.toSet().toList(growable: false),
      createdAtMs: ts,
    );
    _queue.add(op);
    return op;
  }

  /// Enqueues a rename for an existing mapped note (moving `fromPath` -> `toPath`).
  PendingSyncOp enqueueRename({
    required String fromPath,
    required String toPath,
    int? nowMs,
  }) {
    final mapping = getOrCreateMapping(fromPath);
    _mappings[mapping.noteId] = mapping.copyWith(path: toPath);
    final ts = nowMs ?? DateTime.now().millisecondsSinceEpoch;

    final idx = _queue.indexWhere((op) => op.noteId == mapping.noteId);
    if (idx != -1 && _queue[idx].type != PendingSyncOpType.delete) {
      final updated = _queue[idx].copyWith(path: toPath);
      _queue[idx] = updated;
      return updated;
    }

    final op = PendingSyncOp(
      opId: generateUuidV4(),
      type: PendingSyncOpType.rename,
      noteId: mapping.noteId,
      path: toPath,
      baseVersion: mapping.lastSyncedVersion > 0
          ? mapping.lastSyncedVersion
          : null,
      createdAtMs: ts,
    );
    _queue.add(op);
    return op;
  }

  /// Enqueues a soft-delete for [path]. Drops prior pending ops for the same note.
  PendingSyncOp enqueueDelete({
    required String path,
    int? nowMs,
  }) {
    final mapping = getOrCreateMapping(path);
    final ts = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    _queue.removeWhere((op) => op.noteId == mapping.noteId);

    final op = PendingSyncOp(
      opId: generateUuidV4(),
      type: PendingSyncOpType.delete,
      noteId: mapping.noteId,
      path: path,
      baseVersion: mapping.lastSyncedVersion > 0
          ? mapping.lastSyncedVersion
          : null,
      createdAtMs: ts,
    );
    _mappings.remove(mapping.noteId);
    _queue.add(op);
    return op;
  }

  /// Marks [opId] as successfully synced and updates note mapping + status.
  void markOpSynced({
    required String opId,
    required String noteId,
    required String path,
    required int serverVersion,
    required bool isDeleted,
    int? nowMs,
  }) {
    final ts = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    _queue.removeWhere((op) => op.opId == opId);
    if (isDeleted) {
      _mappings.remove(noteId);
    } else {
      _mappings[noteId] = NoteSyncMapping(
        noteId: noteId,
        path: path,
        lastSyncedVersion: serverVersion,
        lastSyncedAtMs: ts,
      );
    }
    lastSyncAtMs = ts;
    lastError = null;
  }

  /// Records a failed sync attempt for [opId].
  void recordOpFailure({
    required String opId,
    required String error,
  }) {
    final idx = _queue.indexWhere((op) => op.opId == opId);
    if (idx != -1) {
      final prev = _queue[idx];
      _queue[idx] = prev.copyWith(
        attempts: prev.attempts + 1,
        lastError: error,
      );
    }
    lastError = error;
  }

  Map<String, dynamic> toJson() => {
    'lastCursor': lastCursor,
    if (lastSyncAtMs != null) 'lastSyncAtMs': lastSyncAtMs,
    if (lastError != null) 'lastError': lastError,
    'mappings': _mappings.values.map((m) => m.toJson()).toList(growable: false),
    'queue': _queue.map((op) => op.toJson()).toList(growable: false),
  };

  factory WorkersSyncState.fromJson(Map<String, dynamic> json) {
    final mappings = <String, NoteSyncMapping>{};
    for (final raw in (json['mappings'] as List<dynamic>? ?? const [])) {
      final mapping = NoteSyncMapping.fromJson(raw as Map<String, dynamic>);
      mappings[mapping.noteId] = mapping;
    }

    final queue = (json['queue'] as List<dynamic>? ?? const [])
        .map((raw) => PendingSyncOp.fromJson(raw as Map<String, dynamic>))
        .toList();

    return WorkersSyncState(
      lastCursor: (json['lastCursor'] as num?)?.toInt() ?? 0,
      lastSyncAtMs: (json['lastSyncAtMs'] as num?)?.toInt(),
      lastError: json['lastError'] as String?,
      mappings: mappings,
      queue: queue,
    );
  }

  /// Atomically writes state JSON via temp file + rename to avoid corruption.
  Future<void> saveToFile(File file) async {
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(toJson()), flush: true);
    await tmp.rename(file.path);
  }

  /// Loads state from [file], returning an empty state if missing.
  static Future<WorkersSyncState> loadFromFile(File file) async {
    if (!await file.exists()) return WorkersSyncState();
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) return WorkersSyncState();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return WorkersSyncState.fromJson(decoded);
  }
}
