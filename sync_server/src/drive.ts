import type { Env } from './types';

const DRIVE_API_BASE = 'https://www.googleapis.com/drive/v3';
const DRIVE_UPLOAD_BASE = 'https://www.googleapis.com/upload/drive/v3';

export interface DriveFileMeta {
  id: string;
  name: string;
  size?: string;
  sha256Checksum?: string;
}

export function isDriveConfigured(env: Env): boolean {
  return Boolean(
    env.GOOGLE_CLIENT_ID &&
      env.GOOGLE_CLIENT_SECRET &&
      env.GOOGLE_REFRESH_TOKEN,
  );
}

/**
 * Exchanges the stored `In production` OAuth refresh token for a short-lived access token.
 * See `docs/sync-requirements.md` §9.3 (do NOT leave OAuth consent screen in Testing mode).
 */
export async function getDriveAccessToken(env: Env): Promise<string> {
  if (!isDriveConfigured(env)) {
    throw new Error('Google Drive OAuth secrets are not configured');
  }

  const body = new URLSearchParams({
    client_id: env.GOOGLE_CLIENT_ID!,
    client_secret: env.GOOGLE_CLIENT_SECRET!,
    refresh_token: env.GOOGLE_REFRESH_TOKEN!,
    grant_type: 'refresh_token',
  });

  const res = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body,
  });

  if (!res.ok) {
    const text = await res.text();
    throw new Error(`Failed to refresh Google OAuth token (${res.status}): ${text}`);
  }

  const json = (await res.json()) as { access_token?: string };
  if (!json.access_token) {
    throw new Error('Google OAuth response did not include access_token');
  }
  return json.access_token;
}

/**
 * Finds a Drive folder by name under an optional parent folder, or creates it.
 */
export async function findOrCreateFolder(
  accessToken: string,
  folderName: string,
  parentFolderId?: string,
): Promise<string> {
  const escapedName = folderName.replace(/\\/g, '\\\\').replace(/'/g, "\\'");
  const parts = [
    `name = '${escapedName}'`,
    "mimeType = 'application/vnd.google-apps.folder'",
    'trashed = false',
  ];
  if (parentFolderId) {
    parts.push(`'${parentFolderId}' in parents`);
  }

  const searchUrl = new URL(`${DRIVE_API_BASE}/files`);
  searchUrl.searchParams.set('q', parts.join(' and '));
  searchUrl.searchParams.set('fields', 'files(id,name)');
  searchUrl.searchParams.set('pageSize', '1');

  const searchRes = await fetch(searchUrl.toString(), {
    headers: { Authorization: `Bearer ${accessToken}` },
  });
  if (!searchRes.ok) {
    throw new Error(`Drive folder lookup failed (${searchRes.status})`);
  }
  const searchJson = (await searchRes.json()) as { files?: { id: string }[] };
  if (searchJson.files && searchJson.files.length > 0) {
    return searchJson.files[0].id;
  }

  const createRes = await fetch(`${DRIVE_API_BASE}/files`, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${accessToken}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({
      name: folderName,
      mimeType: 'application/vnd.google-apps.folder',
      ...(parentFolderId ? { parents: [parentFolderId] } : {}),
    }),
  });
  if (!createRes.ok) {
    throw new Error(`Drive folder create failed (${createRes.status})`);
  }
  const created = (await createRes.json()) as { id: string };
  return created.id;
}

/**
 * Finds a file by exact name inside [folderId], or returns null.
 */
export async function findFileInFolder(
  accessToken: string,
  fileName: string,
  folderId: string,
): Promise<DriveFileMeta | null> {
  const escapedName = fileName.replace(/\\/g, '\\\\').replace(/'/g, "\\'");
  const url = new URL(`${DRIVE_API_BASE}/files`);
  url.searchParams.set(
    'q',
    `name = '${escapedName}' and '${folderId}' in parents and trashed = false`,
  );
  url.searchParams.set('fields', 'files(id,name,size,sha256Checksum)');
  url.searchParams.set('pageSize', '1');

  const res = await fetch(url.toString(), {
    headers: { Authorization: `Bearer ${accessToken}` },
  });
  if (!res.ok) {
    throw new Error(`Drive file lookup failed (${res.status})`);
  }
  const json = (await res.json()) as { files?: DriveFileMeta[] };
  return json.files && json.files.length > 0 ? json.files[0] : null;
}

/**
 * Uploads or updates a file in Google Drive using a resumable upload session
 * so the request body can be streamed without buffering large PDFs in memory.
 */
export async function uploadStreamToDrive(
  accessToken: string,
  params: {
    fileName: string;
    folderId: string;
    existingFileId?: string;
    body: ReadableStream<Uint8Array>;
    sizeBytes: number;
    contentType?: string;
  },
): Promise<DriveFileMeta> {
  const {
    fileName,
    folderId,
    existingFileId,
    body,
    sizeBytes,
    contentType = 'application/octet-stream',
  } = params;

  const initUrl = existingFileId
    ? `${DRIVE_UPLOAD_BASE}/files/${existingFileId}?uploadType=resumable&fields=id,name,size,sha256Checksum`
    : `${DRIVE_UPLOAD_BASE}/files?uploadType=resumable&fields=id,name,size,sha256Checksum`;

  const initRes = await fetch(initUrl, {
    method: existingFileId ? 'PATCH' : 'POST',
    headers: {
      Authorization: `Bearer ${accessToken}`,
      'Content-Type': 'application/json; charset=UTF-8',
      'X-Upload-Content-Type': contentType,
      'X-Upload-Content-Length': String(sizeBytes),
    },
    body: JSON.stringify(
      existingFileId ? { name: fileName } : { name: fileName, parents: [folderId] },
    ),
  });

  if (!initRes.ok) {
    const text = await initRes.text();
    throw new Error(`Drive resumable init failed (${initRes.status}): ${text}`);
  }

  const uploadUrl = initRes.headers.get('Location');
  if (!uploadUrl) {
    throw new Error('Drive resumable init missing Location header');
  }

  const putRes = await fetch(uploadUrl, {
    method: 'PUT',
    headers: {
      'Content-Type': contentType,
      'Content-Length': String(sizeBytes),
    },
    body,
  });

  if (!putRes.ok) {
    const text = await putRes.text();
    throw new Error(`Drive resumable upload failed (${putRes.status}): ${text}`);
  }

  return (await putRes.json()) as DriveFileMeta;
}

/**
 * Streams a file's contents directly from Google Drive.
 */
export async function downloadStreamFromDrive(
  accessToken: string,
  fileId: string,
): Promise<Response> {
  const res = await fetch(`${DRIVE_API_BASE}/files/${fileId}?alt=media`, {
    headers: { Authorization: `Bearer ${accessToken}` },
  });
  return res;
}

/**
 * Sends a failure alert to the optional webhook URL (e.g. Discord Webhook).
 */
export async function sendFailureAlert(env: Env, message: string): Promise<void> {
  if (!env.ALERT_WEBHOOK_URL) return;
  try {
    await fetch(env.ALERT_WEBHOOK_URL, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ content: `[saber-sync-server] ${message}` }),
    });
  } catch (err) {
    console.error('Failed to send failure alert webhook:', err);
  }
}
