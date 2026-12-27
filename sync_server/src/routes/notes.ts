import type { AuthenticatedDevice, Env } from '../types';

interface NoteRow {
  note_id: string;
  path: string;
  version: number;
  storage_tier: 'r2' | 'r2_and_drive' | 'drive' | 'deleted';
  drive_file_id: string | null;
  drive_archived_at: number | null;
  updated_by_device: string | null;
  updated_at: number;
  deleted_at: number | null;
}

interface AssetRow {
  asset_key: string;
  r2_key: string;
  size_bytes: number;
  sha256: string;
  updated_at: number;
}

interface TombstoneRow {
  stroke_id: string;
  device_id: string | null;
  deleted_at: number;
}

interface ChangeJoinRow {
  cursor: number;
  note_id: string;
  change_type: 'upsert' | 'rename' | 'delete';
  version: number;
  device_id: string | null;
  created_at: number;
  path: string;
  storage_tier: 'r2' | 'r2_and_drive' | 'drive' | 'deleted';
  deleted_at: number | null;
}

function formatNote(row: NoteRow) {
  return {
    noteId: row.note_id,
    path: row.path,
    version: row.version,
    storageTier: row.storage_tier,
    driveFileId: row.drive_file_id,
    driveArchivedAt: row.drive_archived_at,
    updatedByDevice: row.updated_by_device,
    updatedAt: row.updated_at,
    deletedAt: row.deleted_at,
  };
}

function isValidNoteId(noteId: string): boolean {
  return /^[a-zA-Z0-9_-]{1,128}$/.test(noteId);
}

function isValidLogicalPath(path: string): boolean {
  if (!path.startsWith('/') || path.length > 512) return false;
  if (path.includes('\0') || path.includes('..')) return false;
  return true;
}

/**
 * GET /changes?since=<cursor>&limit=<1..500>
 * Returns monotonic change entries after `since` for offline catch-up.
 */
export async function handleGetChanges(url: URL, env: Env): Promise<Response> {
  if (!env.DB) {
    return Response.json({ error: 'Database binding (DB) is not configured' }, { status: 503 });
  }

  const sinceRaw = url.searchParams.get('since') ?? '0';
  const limitRaw = url.searchParams.get('limit') ?? '100';

  const since = Number(sinceRaw);
  const limit = Number(limitRaw);

  if (!Number.isInteger(since) || since < 0) {
    return Response.json({ error: 'Invalid "since" cursor' }, { status: 400 });
  }
  if (!Number.isInteger(limit) || limit < 1 || limit > 500) {
    return Response.json({ error: 'Invalid "limit" (must be 1..500)' }, { status: 400 });
  }

  // Fetch limit + 1 to detect whether more pages exist
  const { results } = await env.DB.prepare(
    `SELECT
       c.cursor,
       c.note_id,
       c.change_type,
       c.version,
       c.device_id,
       c.created_at,
       n.path,
       n.storage_tier,
       n.deleted_at
     FROM changes c
     JOIN notes n ON n.note_id = c.note_id
     WHERE c.cursor > ?
     ORDER BY c.cursor ASC
     LIMIT ?`,
  )
    .bind(since, limit + 1)
    .all<ChangeJoinRow>();

  const hasMore = results.length > limit;
  const page = hasMore ? results.slice(0, limit) : results;
  const nextCursor = page.length > 0 ? page[page.length - 1].cursor : since;

  return Response.json({
    changes: page.map((row) => ({
      cursor: row.cursor,
      noteId: row.note_id,
      changeType: row.change_type,
      version: row.version,
      deviceId: row.device_id,
      createdAt: row.created_at,
      path: row.path,
      storageTier: row.storage_tier,
      deletedAt: row.deleted_at,
    })),
    nextCursor,
    hasMore,
  });
}

/**
 * GET /notes
 * Lists active (non-deleted) notes.
 */
export async function handleListNotes(url: URL, env: Env): Promise<Response> {
  if (!env.DB) {
    return Response.json({ error: 'Database binding (DB) is not configured' }, { status: 503 });
  }

  const includeDeleted = url.searchParams.get('includeDeleted') === 'true';
  const query = includeDeleted
    ? 'SELECT * FROM notes ORDER BY updated_at DESC'
    : 'SELECT * FROM notes WHERE deleted_at IS NULL ORDER BY updated_at DESC';

  const { results } = await env.DB.prepare(query).all<NoteRow>();
  return Response.json({ notes: results.map(formatNote) });
}

/**
 * GET /notes/:noteId
 * Returns note metadata, registered assets, and stroke tombstones.
 */
export async function handleGetNote(noteId: string, env: Env): Promise<Response> {
  if (!env.DB) {
    return Response.json({ error: 'Database binding (DB) is not configured' }, { status: 503 });
  }
  if (!isValidNoteId(noteId)) {
    return Response.json({ error: 'Invalid noteId' }, { status: 400 });
  }

  const note = await env.DB.prepare('SELECT * FROM notes WHERE note_id = ? LIMIT 1')
    .bind(noteId)
    .first<NoteRow>();

  if (!note) {
    return Response.json({ error: 'Note not found' }, { status: 404 });
  }

  const [assetsRes, tombstonesRes] = await Promise.all([
    env.DB.prepare(
      'SELECT asset_key, r2_key, size_bytes, sha256, updated_at FROM note_assets WHERE note_id = ? ORDER BY asset_key ASC',
    )
      .bind(noteId)
      .all<AssetRow>(),
    env.DB.prepare(
      'SELECT stroke_id, device_id, deleted_at FROM stroke_tombstones WHERE note_id = ? ORDER BY deleted_at ASC',
    )
      .bind(noteId)
      .all<TombstoneRow>(),
  ]);

  return Response.json({
    note: formatNote(note),
    assets: assetsRes.results.map((a) => ({
      assetKey: a.asset_key,
      sizeBytes: a.size_bytes,
      sha256: a.sha256,
      updatedAt: a.updated_at,
    })),
    tombstones: tombstonesRes.results.map((t) => ({
      strokeId: t.stroke_id,
      deviceId: t.device_id,
      deletedAt: t.deleted_at,
    })),
  });
}

/**
 * PUT /notes/:noteId
 * Creates or updates note metadata with optimistic version check.
 * Body: { path: string, expectedVersion?: number, deletedStrokeIds?: string[] }
 */
export async function handlePutNote(
  noteId: string,
  request: Request,
  env: Env,
  device: AuthenticatedDevice,
): Promise<Response> {
  if (!env.DB) {
    return Response.json({ error: 'Database binding (DB) is not configured' }, { status: 503 });
  }
  if (!isValidNoteId(noteId)) {
    return Response.json({ error: 'Invalid noteId' }, { status: 400 });
  }

  let body: {
    path?: unknown;
    expectedVersion?: unknown;
    deletedStrokeIds?: unknown;
  };
  try {
    body = await request.json();
  } catch {
    return Response.json({ error: 'Invalid JSON body' }, { status: 400 });
  }

  if (typeof body.path !== 'string' || !isValidLogicalPath(body.path)) {
    return Response.json({ error: 'Invalid "path"' }, { status: 400 });
  }

  const expectedVersion =
    body.expectedVersion === undefined ? undefined : Number(body.expectedVersion);
  if (
    expectedVersion !== undefined &&
    (!Number.isInteger(expectedVersion) || expectedVersion < 0)
  ) {
    return Response.json({ error: 'Invalid "expectedVersion"' }, { status: 400 });
  }

  const MAX_TOMBSTONES_PER_REQUEST = 500;
  const deletedStrokeIds: string[] = [];
  if (body.deletedStrokeIds !== undefined) {
    if (!Array.isArray(body.deletedStrokeIds)) {
      return Response.json({ error: '"deletedStrokeIds" must be an array' }, { status: 400 });
    }
    if (body.deletedStrokeIds.length > MAX_TOMBSTONES_PER_REQUEST) {
      return Response.json(
        { error: `Too many deletedStrokeIds (max ${MAX_TOMBSTONES_PER_REQUEST})` },
        { status: 400 },
      );
    }
    for (const id of body.deletedStrokeIds) {
      if (typeof id !== 'string' || id.length === 0 || id.length > 128) {
        return Response.json({ error: 'Invalid stroke ID in deletedStrokeIds' }, { status: 400 });
      }
      deletedStrokeIds.push(id);
    }
  }

  const now = Date.now();
  const existing = await env.DB.prepare('SELECT * FROM notes WHERE note_id = ? LIMIT 1')
    .bind(noteId)
    .first<NoteRow>();

  // Optimistic concurrency check (fast fail before write)
  if (existing && expectedVersion !== undefined && existing.version !== expectedVersion) {
    return Response.json(
      {
        error: 'Version conflict',
        current: formatNote(existing),
      },
      { status: 409 },
    );
  }

  // Ensure no other active note occupies the target path
  const pathConflict = await env.DB.prepare(
    'SELECT note_id FROM notes WHERE path = ? AND deleted_at IS NULL AND note_id != ? LIMIT 1',
  )
    .bind(body.path, noteId)
    .first<{ note_id: string }>();

  if (pathConflict) {
    return Response.json(
      {
        error: 'Path already in use by another note',
        conflictNoteId: pathConflict.note_id,
      },
      { status: 409 },
    );
  }

  const nextVersion = existing ? existing.version + 1 : 1;
  const changeType: 'upsert' | 'rename' =
    existing && existing.deleted_at === null && existing.path !== body.path
      ? 'rename'
      : 'upsert';

  try {
    if (!existing) {
      const statements: D1PreparedStatement[] = [
        env.DB.prepare(
          `INSERT INTO notes (note_id, path, version, storage_tier, updated_by_device, updated_at, deleted_at)
           VALUES (?, ?, ?, 'r2', ?, ?, NULL)`,
        ).bind(noteId, body.path, nextVersion, device.deviceId, now),
        env.DB.prepare(
          `INSERT INTO changes (note_id, change_type, version, device_id, created_at)
           VALUES (?, ?, ?, ?, ?)`,
        ).bind(noteId, changeType, nextVersion, device.deviceId, now),
        ...deletedStrokeIds.map((strokeId) =>
          env.DB!.prepare(
            `INSERT OR IGNORE INTO stroke_tombstones (note_id, stroke_id, device_id, deleted_at)
             VALUES (?, ?, ?, ?)`,
          ).bind(noteId, strokeId, device.deviceId, now),
        ),
      ];
      await env.DB.batch(statements);
    } else {
      // Atomic compare-and-swap on `version` to prevent TOCTOU races
      const updateResult = await env.DB.prepare(
        `UPDATE notes
         SET path = ?, version = ?, storage_tier = 'r2', updated_by_device = ?, updated_at = ?, deleted_at = NULL
         WHERE note_id = ? AND version = ?`,
      )
        .bind(body.path, nextVersion, device.deviceId, now, noteId, existing.version)
        .run();

      if ((updateResult.meta.changes ?? 0) === 0) {
        const latest = await env.DB.prepare('SELECT * FROM notes WHERE note_id = ? LIMIT 1')
          .bind(noteId)
          .first<NoteRow>();
        return Response.json(
          {
            error: 'Version conflict',
            current: latest ? formatNote(latest) : null,
          },
          { status: 409 },
        );
      }

      const logStatements: D1PreparedStatement[] = [
        env.DB.prepare(
          `INSERT INTO changes (note_id, change_type, version, device_id, created_at)
           VALUES (?, ?, ?, ?, ?)`,
        ).bind(noteId, changeType, nextVersion, device.deviceId, now),
        ...deletedStrokeIds.map((strokeId) =>
          env.DB!.prepare(
            `INSERT OR IGNORE INTO stroke_tombstones (note_id, stroke_id, device_id, deleted_at)
             VALUES (?, ?, ?, ?)`,
          ).bind(noteId, strokeId, device.deviceId, now),
        ),
      ];
      await env.DB.batch(logStatements);
    }
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    if (message.includes('UNIQUE constraint failed')) {
      return Response.json({ error: 'Conflict' }, { status: 409 });
    }
    throw err;
  }

  const updated = await env.DB.prepare('SELECT * FROM notes WHERE note_id = ? LIMIT 1')
    .bind(noteId)
    .first<NoteRow>();

  return Response.json(
    { note: updated ? formatNote(updated) : null },
    { status: existing ? 200 : 201 },
  );
}

/**
 * DELETE /notes/:noteId
 * Soft-deletes a note and records a delete event in `changes`.
 */
export async function handleDeleteNote(
  noteId: string,
  env: Env,
  device: AuthenticatedDevice,
): Promise<Response> {
  if (!env.DB) {
    return Response.json({ error: 'Database binding (DB) is not configured' }, { status: 503 });
  }
  if (!isValidNoteId(noteId)) {
    return Response.json({ error: 'Invalid noteId' }, { status: 400 });
  }

  const existing = await env.DB.prepare('SELECT * FROM notes WHERE note_id = ? LIMIT 1')
    .bind(noteId)
    .first<NoteRow>();

  if (!existing) {
    return Response.json({ error: 'Note not found' }, { status: 404 });
  }

  if (existing.deleted_at !== null) {
    return Response.json({ note: formatNote(existing) }, { status: 200 });
  }

  const now = Date.now();
  const nextVersion = existing.version + 1;

  await env.DB.batch([
    env.DB.prepare(
      `UPDATE notes
       SET version = ?, storage_tier = 'deleted', updated_by_device = ?, updated_at = ?, deleted_at = ?
       WHERE note_id = ?`,
    ).bind(nextVersion, device.deviceId, now, now, noteId),
    env.DB.prepare(
      `INSERT INTO changes (note_id, change_type, version, device_id, created_at)
       VALUES (?, 'delete', ?, ?, ?)`,
    ).bind(noteId, nextVersion, device.deviceId, now),
  ]);

  const updated = await env.DB.prepare('SELECT * FROM notes WHERE note_id = ? LIMIT 1')
    .bind(noteId)
    .first<NoteRow>();

  return Response.json({ note: updated ? formatNote(updated) : null });
}
