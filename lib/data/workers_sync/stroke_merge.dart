/// Pure merge helpers for stroke-level union + tombstone deletion.
///
/// Rules (see `docs/sync-requirements.md` §9.1):
/// - Stroke addition: set union by `id`
/// - Stroke deletion: tombstones win (deleted IDs are removed)
/// - Strokes without an `id` (legacy `.sbn2` notes): preserved in local order
library;

/// Merges [local] and [remote] stroke lists into a single deduplicated list.
///
/// - Any item whose `id` is present in [tombstoneIds] is dropped.
/// - Items with the same non-null `id` are deduplicated (keeping [local] first).
/// - Items without an `id` (legacy strokes) are kept from [local] only,
///   avoiding accidental duplication on repeated merges.
List<T> mergeStrokesById<T>({
  required List<T> local,
  required List<T> remote,
  required String? Function(T item) idOf,
  Set<String> tombstoneIds = const {},
}) {
  final result = <T>[];
  final seenIds = <String>{};

  for (final item in local) {
    final id = idOf(item);
    if (id == null) {
      result.add(item);
      continue;
    }
    if (tombstoneIds.contains(id)) continue;
    if (seenIds.add(id)) {
      result.add(item);
    }
  }

  for (final item in remote) {
    final id = idOf(item);
    if (id == null) continue;
    if (tombstoneIds.contains(id)) continue;
    if (seenIds.add(id)) {
      result.add(item);
    }
  }

  return result;
}
