import 'package:flutter_test/flutter_test.dart';
import 'package:saber/data/workers_sync/stroke_merge.dart';

class _FakeStroke {
  const _FakeStroke(this.id, this.label);
  final String? id;
  final String label;
}

void main() {
  group('mergeStrokesById', () {
    test('unions distinct stroke IDs preserving local order', () {
      final merged = mergeStrokesById<_FakeStroke>(
        local: const [_FakeStroke('a', 'local-a'), _FakeStroke('b', 'local-b')],
        remote: const [_FakeStroke('b', 'remote-b'), _FakeStroke('c', 'remote-c')],
        idOf: (s) => s.id,
      );

      expect(merged.map((s) => s.label).toList(), ['local-a', 'local-b', 'remote-c']);
    });

    test('removes strokes present in tombstones from both local and remote', () {
      final merged = mergeStrokesById<_FakeStroke>(
        local: const [_FakeStroke('a', 'local-a'), _FakeStroke('b', 'local-b')],
        remote: const [_FakeStroke('b', 'remote-b'), _FakeStroke('c', 'remote-c')],
        idOf: (s) => s.id,
        tombstoneIds: const {'b'},
      );

      expect(merged.map((s) => s.id).toList(), ['a', 'c']);
    });

    test('keeps legacy local strokes without id and does not duplicate remote ones', () {
      final merged = mergeStrokesById<_FakeStroke>(
        local: const [_FakeStroke(null, 'legacy-local'), _FakeStroke('a', 'local-a')],
        remote: const [_FakeStroke(null, 'legacy-remote'), _FakeStroke('b', 'remote-b')],
        idOf: (s) => s.id,
      );

      expect(merged.map((s) => s.label).toList(), [
        'legacy-local',
        'local-a',
        'remote-b',
      ]);
    });

    test('returns empty list when all strokes are tombstoned', () {
      final merged = mergeStrokesById<_FakeStroke>(
        local: const [_FakeStroke('a', 'local-a')],
        remote: const [_FakeStroke('b', 'remote-b')],
        idOf: (s) => s.id,
        tombstoneIds: const {'a', 'b'},
      );

      expect(merged, isEmpty);
    });
  });
}
