import type { AuthenticatedDevice, Env } from './types';

interface DeviceRow {
  device_id: string;
  name: string;
  revoked_at: number | null;
}

/**
 * Extracts a bearer token from the Authorization header.
 * Returns null if the header is missing or malformed.
 */
export function extractBearerToken(request: Request): string | null {
  const header = request.headers.get('Authorization');
  if (!header) return null;

  const parts = header.trim().split(/\s+/);
  if (parts.length !== 2) return null;

  const [scheme, token] = parts;
  if (scheme.toLowerCase() !== 'bearer' || !token) return null;

  return token;
}

/**
 * Computes the lowercase hex SHA-256 digest of a string using Web Crypto API.
 */
export async function sha256Hex(input: string): Promise<string> {
  const bytes = new TextEncoder().encode(input);
  const digest = await crypto.subtle.digest('SHA-256', bytes);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

/**
 * Authenticates a request against the D1 `devices` table.
 * Rejects missing tokens, unknown tokens, and revoked devices.
 */
export async function authenticateDevice(
  request: Request,
  env: Env,
): Promise<{ device: AuthenticatedDevice } | { response: Response }> {
  if (!env.DB) {
    return {
      response: Response.json(
        { error: 'Database binding (DB) is not configured' },
        { status: 503 },
      ),
    };
  }

  const token = extractBearerToken(request);
  if (!token) {
    return {
      response: Response.json(
        { error: 'Missing or invalid Authorization header' },
        { status: 401 },
      ),
    };
  }

  const tokenHash = await sha256Hex(token);
  const row = await env.DB.prepare(
    'SELECT device_id, name, revoked_at FROM devices WHERE token_hash = ? LIMIT 1',
  )
    .bind(tokenHash)
    .first<DeviceRow>();

  if (!row) {
    return {
      response: Response.json({ error: 'Invalid token' }, { status: 401 }),
    };
  }

  if (row.revoked_at !== null) {
    return {
      response: Response.json({ error: 'Device token revoked' }, { status: 403 }),
    };
  }

  return {
    device: {
      deviceId: row.device_id,
      name: row.name,
    },
  };
}
