import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:saber/data/workers_sync/workers_sync_client.dart';
import 'package:saber/data/workers_sync/workers_sync_models.dart';
import 'package:saber/data/workers_sync/workers_sync_state.dart';

/// Callbacks bridging [WorkersSyncEngine] to the local filesystem
/// so the engine remains decoupled from Flutter widgets and unit-testable.
class WorkersSyncLocalAdapter {
  const WorkersSyncLocalAdapter({
    required this.readBytes,
    required this.writeBytes,
    required this.deleteFile,
    required this.moveFile,
    required this.listAssetKeys,
  });

  final Future<Uint8List?> Function(String relativeNotePath, String assetKey)
  readBytes;
  final Future<void> Function(
    String relativeNotePath,
    String assetKey,
    Uint8List bytes,
  )
  writeBytes;
  final Future<void> Function(String relativeNotePath) deleteFile;
  final Future<void> Function(String fromPath, String toPath) moveFile;
  final Future<List<String>> Function(String relativeNotePath) listAssetKeys;
}

/// Core Phase 1 MVP sync engine:
/// - Serializes all state persistence and push/pull cycles
/// - Drains the persistent offline queue to `sync_server`
/// - Pulls remote changes via global monotonic `cursor`
/// - Exposes status fields for UI indicators (`isSyncing`, `pendingCount`,
///   `lastSyncAtMs`, `lastError`)
class WorkersSyncEngine extends ChangeNotifier {
  WorkersSyncEngine({
    required this.client,
    required this.state,
    required this.stateFile,
    required this.local,
  });

  static final log = Logger('WorkersSyncEngine');

  final WorkersSyncClient client;
  final WorkersSyncState state;
  final File stateFile;
  final WorkersSyncLocalAdapter local;

  bool _isSyncing = false;
  bool get isSyncing => _isSyncing;
  int get pendingCount => state.pendingCount;
  int? get lastSyncAtMs => state.lastSyncAtMs;
  String? get lastError => state.lastError;

  Future<void> _persistChain = Future<void>.value();

  /// Serializes writes to [stateFile] so concurrent callers never race on `.tmp`.
  Future<void> persistState() {
    _persistChain = _persistChain.then((_) async {
      try {
        await state.saveToFile(stateFile);
      } catch (e, st) {
        log.warning('Failed to persist workers sync state: $e', e, st);
      }
    });
    return _persistChain;
  }

  /// Extracts the base `.sbn2` path when [relativePath] is a note asset
  /// (e.g. `/math/a.sbn2.0` -> `/math/a.sbn2`, `/math/a.sbn2.p` -> `/math/a.sbn2`).
  static String normalizeNotePath(String relativePath) {
    final assetMatch = RegExp(r'^(.+\.sbn2?)\.[\dp]+$').firstMatch(relativePath);
    if (assetMatch != null) return assetMatch.group(1)!;
    return relativePath;
  }

  Future<void> enqueueLocalWrite(
    String relativePath, {
    List<String> deletedStrokeIds = const [],
  }) async {
    if (!relativePath.endsWith('.sbn2') &&
        !RegExp(r'\.sbn2\.[\dp]+$').hasMatch(relativePath)) {
      return;
    }
    final notePath = normalizeNotePath(relativePath);
    state.enqueueUpsert(path: notePath, deletedStrokeIds: deletedStrokeIds);
    notifyListeners();
    await persistState();
  }

  Future<void> enqueueLocalMove(String fromPath, String toPath) async {
    if (!fromPath.endsWith('.sbn2') || !toPath.endsWith('.sbn2')) return;
    state.enqueueRename(fromPath: fromPath, toPath: toPath);
    notifyListeners();
    await persistState();
  }

  Future<void> enqueueLocalDelete(String relativePath) async {
    if (!relativePath.endsWith('.sbn2')) return;
    state.enqueueDelete(path: relativePath);
    notifyListeners();
    await persistState();
  }

  /// Runs a full push -> pull sync cycle. No-op if already syncing.
  Future<void> syncNow() async {
    if (_isSyncing) return;
    _isSyncing = true;
    notifyListeners();

    try {
      await _pushPendingOps();
      await _pullRemoteChanges();
    } catch (e, st) {
      log.warning('Workers sync cycle failed: $e', e, st);
      state.lastError = e.toString();
    } finally {
      _isSyncing = false;
      await persistState();
      notifyListeners();
    }
  }

  Future<void> _pushPendingOps() async {
    // Snapshot current queue so newly enqueued ops run on the next cycle.
    final snapshot = List<PendingSyncOp>.from(state.queue);
    for (final op in snapshot) {
      try {
        switch (op.type) {
          case PendingSyncOpType.upsert:
            await _pushUpsert(op);
          case PendingSyncOpType.rename:
            await _pushRename(op);
          case PendingSyncOpType.delete:
            await _pushDelete(op);
        }
      } on WorkersSyncConflictException catch (e) {
        log.warning('Sync conflict for ${op.noteId}: ${e.message}');
        // Do NOT advance lastSyncedVersion here; otherwise pull would skip
        // downloading the conflicting remote version before reconciliation.
        state.recordOpFailure(opId: op.opId, error: 'conflict: ${e.message}');
      } on TimeoutException catch (e) {
        state.recordOpFailure(opId: op.opId, error: 'timeout: $e');
        break; // Stop draining on connectivity issue
      } on SocketException catch (e) {
        state.recordOpFailure(opId: op.opId, error: 'offline: $e');
        break; // Stop draining while offline
      } catch (e) {
        state.recordOpFailure(opId: op.opId, error: e.toString());
      }
      await persistState();
    }
  }

  Future<void> _pushUpsert(PendingSyncOp op) async {
    // 1. Ensure note metadata exists on the server before uploading assets.
    final meta = await client.putNote(
      noteId: op.noteId,
      path: op.path,
      expectedVersion: op.baseVersion,
      deletedStrokeIds: op.deletedStrokeIds,
    );

    // 2. Upload all local assets (`main`, `p`, `0`, `1`, ...).
    final assetKeys = await local.listAssetKeys(op.path);
    for (final key in assetKeys) {
      final bytes = await local.readBytes(op.path, key);
      if (bytes == null || bytes.isEmpty) continue;
      await client.putAsset(
        noteId: op.noteId,
        assetKey: key,
        bytes: bytes,
      );
    }

    state.markOpSynced(
      opId: op.opId,
      noteId: meta.noteId,
      path: meta.path,
      serverVersion: meta.version,
      isDeleted: meta.isDeleted,
    );
  }

  Future<void> _pushRename(PendingSyncOp op) async {
    final meta = await client.putNote(
      noteId: op.noteId,
      path: op.path,
      expectedVersion: op.baseVersion,
    );
    state.markOpSynced(
      opId: op.opId,
      noteId: meta.noteId,
      path: meta.path,
      serverVersion: meta.version,
      isDeleted: meta.isDeleted,
    );
  }

  Future<void> _pushDelete(PendingSyncOp op) async {
    final meta = await client.deleteNote(op.noteId);
    state.markOpSynced(
      opId: op.opId,
      noteId: meta.noteId,
      path: meta.path,
      serverVersion: meta.version,
      isDeleted: true,
    );
  }

  Future<void> _pullRemoteChanges() async {
    var hasMore = true;
    while (hasMore) {
      final page = await client.getChanges(since: state.lastCursor, limit: 100);
      for (final change in page.changes) {
        await _applyRemoteChange(change);
        if (change.cursor > state.lastCursor) {
          state.lastCursor = change.cursor;
        }
      }
      hasMore = page.hasMore;
      await persistState();
    }
    state.lastSyncAtMs = DateTime.now().millisecondsSinceEpoch;
    state.lastError = null;
  }

  Future<void> _applyRemoteChange(SyncChangeEntry change) async {
    final existing = state.findByNoteId(change.noteId);

    // Skip if local state already has this version or newer.
    if (existing != null && existing.lastSyncedVersion >= change.version) {
      return;
    }

    // Do not clobber a note that still has unsent local edits.
    final hasPending = state.queue.any((op) => op.noteId == change.noteId);
    if (hasPending) {
      log.info('Deferring remote change for ${change.noteId} (pending local op)');
      return;
    }

    if (change.changeType == SyncChangeType.delete ||
        change.storageTier == NoteStorageTier.deleted ||
        change.deletedAt != null) {
      if (existing != null) {
        await local.deleteFile(existing.path);
      }
      await local.deleteFile(change.path);
      state.removeMapping(change.noteId);
      return;
    }

    if (change.changeType == SyncChangeType.rename &&
        existing != null &&
        existing.path != change.path) {
      await local.moveFile(existing.path, change.path);
    }

    final detail = await client.getNote(change.noteId);
    for (final asset in detail.assets) {
      try {
        final downloaded = await client.getAsset(
          noteId: change.noteId,
          assetKey: asset.assetKey,
        );
        await local.writeBytes(change.path, asset.assetKey, downloaded.bytes);
      } on WorkersSyncException catch (e) {
        if (e.statusCode == 404) {
          // Archived to Drive (Phase 3 will fetch on demand)
          log.info('Asset ${asset.assetKey} for ${change.noteId} not in R2');
          continue;
        }
        rethrow;
      }
    }

    state.upsertRemoteMapping(
      noteId: detail.note.noteId,
      path: detail.note.path,
      version: detail.note.version,
    );
  }
}
