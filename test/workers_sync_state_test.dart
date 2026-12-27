import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saber/data/workers_sync/workers_sync_state.dart';

void main() {
  group('WorkersSyncState', () {
    test('creates stable noteId mapping for path', () {
      final state = WorkersSyncState();
      final first = state.getOrCreateMapping('/math/lecture1.sbn2');
      final second = state.getOrCreateMapping('/math/lecture1.sbn2');

      expect(first.noteId, second.noteId);
      expect(first.noteId.length, 36);
      expect(state.findByPath('/math/lecture1.sbn2')?.noteId, first.noteId);
    });

    test('coalesces repeated upserts and unions deletedStrokeIds', () {
      final state = WorkersSyncState();
      final op1 = state.enqueueUpsert(
        path: '/notes/a.sbn2',
        deletedStrokeIds: const ['s1', 's2'],
        nowMs: 1000,
      );
      final op2 = state.enqueueUpsert(
        path: '/notes/a.sbn2',
        deletedStrokeIds: const ['s2', 's3'],
        nowMs: 2000,
      );

      expect(state.pendingCount, 1);
      expect(op2.opId, op1.opId);
      expect(op2.deletedStrokeIds, ['s1', 's2', 's3']);
    });

    test('rename updates mapping path and coalesces pending upsert', () {
      final state = WorkersSyncState();
      final up = state.enqueueUpsert(path: '/notes/old.sbn2', nowMs: 1000);
      final ren = state.enqueueRename(
        fromPath: '/notes/old.sbn2',
        toPath: '/notes/new.sbn2',
        nowMs: 2000,
      );

      expect(state.pendingCount, 1);
      expect(ren.noteId, up.noteId);
      expect(ren.path, '/notes/new.sbn2');
      expect(state.findByPath('/notes/old.sbn2'), isNull);
      expect(state.findByPath('/notes/new.sbn2')?.noteId, up.noteId);
    });

    test('delete drops prior pending ops for same note', () {
      final state = WorkersSyncState();
      final up = state.enqueueUpsert(path: '/notes/a.sbn2', nowMs: 1000);
      final del = state.enqueueDelete(path: '/notes/a.sbn2', nowMs: 2000);

      expect(state.pendingCount, 1);
      expect(del.noteId, up.noteId);
      expect(del.type, PendingSyncOpType.delete);
      expect(state.findByPath('/notes/a.sbn2'), isNull);
    });

    test('recreating note at same path after delete gets a new noteId', () {
      final state = WorkersSyncState();
      final del = state.enqueueDelete(path: '/notes/a.sbn2', nowMs: 1000);
      final recreated = state.enqueueUpsert(path: '/notes/a.sbn2', nowMs: 2000);

      expect(recreated.noteId, isNot(del.noteId));
      expect(state.pendingCount, 2);
      expect(state.queue.first.type, PendingSyncOpType.delete);
      expect(state.queue.last.type, PendingSyncOpType.upsert);
    });

    test('persists and restores state atomically via file', () async {
      final dir = await Directory.systemTemp.createTemp('workers_sync_test_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });

      final file = File('${dir.path}/sync_state.json');
      final original = WorkersSyncState(lastCursor: 42);
      final op = original.enqueueUpsert(
        path: '/notes/persist.sbn2',
        deletedStrokeIds: const ['s9'],
        nowMs: 5000,
      );
      original.recordOpFailure(opId: op.opId, error: 'offline');
      await original.saveToFile(file);

      final loaded = await WorkersSyncState.loadFromFile(file);
      expect(loaded.lastCursor, 42);
      expect(loaded.lastError, 'offline');
      expect(loaded.pendingCount, 1);
      expect(loaded.queue.first.attempts, 1);
      expect(loaded.queue.first.deletedStrokeIds, ['s9']);
      expect(loaded.findByPath('/notes/persist.sbn2')?.noteId, op.noteId);
    });
  });
}
