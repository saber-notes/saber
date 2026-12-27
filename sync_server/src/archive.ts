import {
  findFileInFolder,
  findOrCreateFolder,
  getDriveAccessToken,
  isDriveConfigured,
  sendFailureAlert,
  uploadStreamToDrive,
} from './drive';
import type { Env } from './types';

interface ArchivableNoteRow {
  note_id: string;
  storage_tier: 'r2' | 'r2_and_drive';
  drive_file_id: string | null;
  updated_at: number;
}

interface AssetRow {
  asset_key: string;
  r2_key: string;
  size_bytes: number;
  sha256: string;
}

export interface ArchiveSummary {
  skipped: boolean;
  archivedNotes: number;
  deletedFromR2: number;
  failures: string[];
}

const DEFAULT_ARCHIVE_AFTER_HOURS = 48;

/**
 * Nightly Cron job moving stale notes from R2 to Google Drive.
 *
 * Safety rules (see `docs/sync-requirements.md` §9.6):
 * 1. Only considers notes untouched for at least `ARCHIVE_AFTER_HOURS` (default 48h).
 * 2. Streams every asset of a note to Drive and verifies size (+ SHA-256 when returned).
 * 3. Marks the note `r2_and_drive` only after ALL assets pass verification.
 * 4. Deletes assets from R2 only after verification succeeds.
 */
export async function runNightlyArchive(env: Env): Promise<ArchiveSummary> {
  const summary: ArchiveSummary = {
    skipped: false,
    archivedNotes: 0,
    deletedFromR2: 0,
    failures: [],
  };

  if (!env.DB || !env.NOTES_BUCKET || !isDriveConfigured(env)) {
    summary.skipped = true;
    return summary;
  }

  const parsedHours = Number(env.ARCHIVE_AFTER_HOURS ?? DEFAULT_ARCHIVE_AFTER_HOURS);
  const archiveAfterHours =
    Number.isFinite(parsedHours) && parsedHours >= 0
      ? parsedHours
      : DEFAULT_ARCHIVE_AFTER_HOURS;
  const cutoffMs = Date.now() - archiveAfterHours * 60 * 60 * 1000;

  let accessToken: string;
  try {
    accessToken = await getDriveAccessToken(env);
  } catch (err) {
    const msg = `Archive aborted (OAuth refresh failed): ${err instanceof Error ? err.message : String(err)}`;
    summary.failures.push(msg);
    await sendFailureAlert(env, msg);
    return summary;
  }

  const { results: candidates } = await env.DB.prepare(
    `SELECT note_id, storage_tier, drive_file_id, updated_at
     FROM notes
     WHERE storage_tier IN ('r2', 'r2_and_drive')
       AND deleted_at IS NULL
       AND updated_at <= ?
     ORDER BY updated_at ASC
     LIMIT 50`,
  )
    .bind(cutoffMs)
    .all<ArchivableNoteRow>();

  for (const note of candidates) {
    try {
      const { results: assets } = await env.DB.prepare(
        `SELECT asset_key, r2_key, size_bytes, sha256
         FROM note_assets
         WHERE note_id = ?
         ORDER BY asset_key ASC`,
      )
        .bind(note.note_id)
        .all<AssetRow>();

      if (assets.length === 0) continue;

      const folderId =
        note.drive_file_id ??
        (await findOrCreateFolder(accessToken, note.note_id, env.GOOGLE_DRIVE_FOLDER_ID));

      // Step 1: Upload and verify every asset before touching R2.
      for (const asset of assets) {
        const r2Obj = await env.NOTES_BUCKET.get(asset.r2_key);
        if (!r2Obj) {
          throw new Error(`Missing R2 object ${asset.r2_key} for note ${note.note_id}`);
        }

        const existingFile = await findFileInFolder(accessToken, asset.asset_key, folderId);
        const driveMeta = await uploadStreamToDrive(accessToken, {
          fileName: asset.asset_key,
          folderId,
          existingFileId: existingFile?.id,
          body: r2Obj.body,
          sizeBytes: r2Obj.size,
          contentType: r2Obj.httpMetadata?.contentType ?? 'application/octet-stream',
        });

        const driveSize = Number(driveMeta.size);
        if (!Number.isFinite(driveSize) || driveSize !== r2Obj.size) {
          throw new Error(
            `Size mismatch for ${note.note_id}/${asset.asset_key}: R2=${r2Obj.size}, Drive=${driveMeta.size}`,
          );
        }

        if (
          driveMeta.sha256Checksum &&
          driveMeta.sha256Checksum.toLowerCase() !== asset.sha256.toLowerCase()
        ) {
          throw new Error(
            `SHA-256 mismatch for ${note.note_id}/${asset.asset_key}`,
          );
        }
      }

      const now = Date.now();
      await env.DB.prepare(
        `UPDATE notes
         SET storage_tier = 'r2_and_drive',
             drive_file_id = ?,
             drive_archived_at = ?
         WHERE note_id = ?`,
      )
        .bind(folderId, now, note.note_id)
        .run();

      // Step 2: Delete from R2 only after all assets passed verification.
      const keysToDelete = assets.map((a) => a.r2_key);
      await env.NOTES_BUCKET.delete(keysToDelete);
      summary.deletedFromR2 += keysToDelete.length;

      await env.DB.prepare(
        `UPDATE notes SET storage_tier = 'drive' WHERE note_id = ?`,
      )
        .bind(note.note_id)
        .run();

      summary.archivedNotes += 1;
    } catch (err) {
      const msg = `Failed to archive ${note.note_id}: ${err instanceof Error ? err.message : String(err)}`;
      console.error(msg);
      summary.failures.push(msg);
    }
  }

  if (summary.failures.length > 0) {
    await sendFailureAlert(
      env,
      `Nightly archive finished with ${summary.failures.length} failure(s):\n${summary.failures.slice(0, 5).join('\n')}`,
    );
  }

  return summary;
}
