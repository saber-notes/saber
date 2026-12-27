import {
  downloadStreamFromDrive,
  findFileInFolder,
  getDriveAccessToken,
  isDriveConfigured,
} from '../drive';
import type { AuthenticatedDevice, Env } from '../types';

interface NoteCheckRow {
  note_id: string;
  storage_tier: 'r2' | 'r2_and_drive' | 'drive' | 'deleted';
  drive_file_id: string | null;
}

interface AssetLookupRow {
  r2_key: string;
  size_bytes: number;
  sha256: string;
}

function isValidNoteId(noteId: string): boolean {
  return /^[a-zA-Z0-9_-]{1,128}$/.test(noteId);
}

/**
 * Valid asset keys for a Saber note:
 * - "main" (note.sbn2)
 * - "p" (preview thumbnail note.sbn2.p)
 * - numeric asset index: "0", "1", "2", ...
 */
function isValidAssetKey(assetKey: string): boolean {
  return assetKey === 'main' || assetKey === 'p' || /^\d+$/.test(assetKey);
}

function isValidSha256Hex(value: string): boolean {
  return /^[a-fA-F0-9]{64}$/.test(value);
}

function buildR2Key(noteId: string, assetKey: string): string {
  return `notes/${noteId}/${assetKey}`;
}

/**
 * PUT /notes/:noteId/assets/:assetKey
 * Streams the request body directly into R2 without buffering the full payload in memory.
 * Header `X-Content-SHA256` (64-char hex) is required for server-side integrity verification by R2.
 */
export async function handlePutAsset(
  noteId: string,
  assetKey: string,
  request: Request,
  env: Env,
  device: AuthenticatedDevice,
): Promise<Response> {
  if (!env.DB) {
    return Response.json({ error: 'Database binding (DB) is not configured' }, { status: 503 });
  }
  if (!env.NOTES_BUCKET) {
    return Response.json({ error: 'R2 binding (NOTES_BUCKET) is not configured' }, { status: 503 });
  }
  if (!isValidNoteId(noteId) || !isValidAssetKey(assetKey)) {
    return Response.json({ error: 'Invalid noteId or assetKey' }, { status: 400 });
  }
  if (!request.body) {
    return Response.json({ error: 'Request body is required' }, { status: 400 });
  }

  const note = await env.DB.prepare('SELECT note_id, storage_tier FROM notes WHERE note_id = ? LIMIT 1')
    .bind(noteId)
    .first<NoteCheckRow>();

  if (!note) {
    return Response.json({ error: 'Note not found' }, { status: 404 });
  }

  const shaHeader = request.headers.get('X-Content-SHA256')?.trim().toLowerCase() ?? null;
  if (shaHeader === null || !isValidSha256Hex(shaHeader)) {
    return Response.json(
      { error: 'Missing or invalid X-Content-SHA256 header (expected 64-char hex)' },
      { status: 400 },
    );
  }

  const r2Key = buildR2Key(noteId, assetKey);
  const contentType = request.headers.get('Content-Type') ?? 'application/octet-stream';

  let r2Object: R2Object | null;
  try {
    r2Object = await env.NOTES_BUCKET.put(r2Key, request.body, {
      sha256: shaHeader,
      httpMetadata: { contentType },
      customMetadata: {
        noteId,
        assetKey,
        uploadedBy: device.deviceId,
      },
    });
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    if (message.toLowerCase().includes('checksum') || message.toLowerCase().includes('sha256')) {
      return Response.json({ error: 'SHA-256 checksum mismatch' }, { status: 422 });
    }
    throw err;
  }

  if (!r2Object) {
    return Response.json({ error: 'Failed to store asset in R2' }, { status: 500 });
  }

  const now = Date.now();
  const storedSha256 = shaHeader;

  await env.DB.batch([
    env.DB.prepare(
      `INSERT INTO note_assets (note_id, asset_key, r2_key, size_bytes, sha256, updated_at)
       VALUES (?, ?, ?, ?, ?, ?)
       ON CONFLICT(note_id, asset_key) DO UPDATE SET
         r2_key = excluded.r2_key,
         size_bytes = excluded.size_bytes,
         sha256 = excluded.sha256,
         updated_at = excluded.updated_at`,
    ).bind(noteId, assetKey, r2Key, r2Object.size, storedSha256, now),
    env.DB.prepare(
      `UPDATE notes
       SET storage_tier = CASE WHEN storage_tier = 'drive' THEN 'r2_and_drive' ELSE storage_tier END,
           updated_by_device = ?,
           updated_at = ?
       WHERE note_id = ?`,
    ).bind(device.deviceId, now, noteId),
  ]);

  return Response.json({
    noteId,
    assetKey,
    sizeBytes: r2Object.size,
    sha256: storedSha256,
    etag: r2Object.etag,
    updatedAt: now,
  });
}

/**
 * GET /notes/:noteId/assets/:assetKey
 * Streams the asset body directly from R2.
 * Returns 404 when archived to Drive (Phase 3 will add Drive fallback here).
 */
export async function handleGetAsset(
  noteId: string,
  assetKey: string,
  env: Env,
): Promise<Response> {
  if (!env.DB) {
    return Response.json({ error: 'Database binding (DB) is not configured' }, { status: 503 });
  }
  if (!env.NOTES_BUCKET) {
    return Response.json({ error: 'R2 binding (NOTES_BUCKET) is not configured' }, { status: 503 });
  }
  if (!isValidNoteId(noteId) || !isValidAssetKey(assetKey)) {
    return Response.json({ error: 'Invalid noteId or assetKey' }, { status: 400 });
  }

  const note = await env.DB.prepare(
    'SELECT note_id, storage_tier, drive_file_id FROM notes WHERE note_id = ? LIMIT 1',
  )
    .bind(noteId)
    .first<NoteCheckRow>();

  if (!note) {
    return Response.json({ error: 'Note not found' }, { status: 404 });
  }

  const asset = await env.DB.prepare(
    'SELECT r2_key, size_bytes, sha256 FROM note_assets WHERE note_id = ? AND asset_key = ? LIMIT 1',
  )
    .bind(noteId, assetKey)
    .first<AssetLookupRow>();

  if (!asset) {
    return Response.json({ error: 'Asset not found' }, { status: 404 });
  }

  const r2Object = await env.NOTES_BUCKET.get(asset.r2_key);
  if (r2Object) {
    const headers = new Headers();
    r2Object.writeHttpMetadata(headers);
    headers.set('etag', r2Object.httpEtag);
    headers.set('X-Content-SHA256', asset.sha256);
    headers.set('X-Storage-Source', 'r2');

    return new Response(r2Object.body, {
      status: 200,
      headers,
    });
  }

  // R2 cache miss: fall back to Google Drive when archived (Phase 3).
  if (
    note.storage_tier !== 'deleted' &&
    note.drive_file_id &&
    isDriveConfigured(env)
  ) {
    try {
      const accessToken = await getDriveAccessToken(env);
      const driveFile = await findFileInFolder(accessToken, assetKey, note.drive_file_id);
      if (driveFile) {
        const driveRes = await downloadStreamFromDrive(accessToken, driveFile.id);
        if (driveRes.ok && driveRes.body) {
          const headers = new Headers();
          headers.set(
            'Content-Type',
            driveRes.headers.get('Content-Type') ?? 'application/octet-stream',
          );
          headers.set('X-Content-SHA256', asset.sha256);
          headers.set('X-Storage-Source', 'drive');
          return new Response(driveRes.body, {
            status: 200,
            headers,
          });
        }
      }
    } catch (err) {
      const message = err instanceof Error ? err.message : String(err);
      console.error(`Drive fallback failed for ${noteId}/${assetKey}:`, message);
      return Response.json(
        { error: 'Failed to retrieve asset from Google Drive' },
        { status: 502 },
      );
    }
  }

  return Response.json(
    {
      error: 'Asset not in hot storage',
      storageTier: note.storage_tier,
    },
    { status: 404 },
  );
}
