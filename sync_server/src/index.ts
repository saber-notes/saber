import { runNightlyArchive } from './archive';
import { authenticateDevice } from './auth';
import { handleGetAsset, handlePutAsset } from './routes/assets';
import {
  handleDeleteNote,
  handleGetChanges,
  handleGetNote,
  handleListNotes,
  handlePutNote,
} from './routes/notes';
import type { Env } from './types';

export { SyncHub } from './sync_hub';

const NOTE_ROUTE_RE = /^\/notes\/([^/]+)$/;
const ASSET_ROUTE_RE = /^\/notes\/([^/]+)\/assets\/([^/]+)$/;

function safeDecodeURIComponent(value: string): string | null {
  try {
    return decodeURIComponent(value);
  } catch {
    return null;
  }
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    const { pathname } = url;
    const method = request.method;

    // Public health check
    if (method === 'GET' && pathname === '/health') {
      return Response.json({
        ok: true,
        service: 'saber-sync-server',
        phase: 'phase1-mvp-api',
      });
    }

    // All other routes require a valid, non-revoked device bearer token
    const auth = await authenticateDevice(request, env);
    if ('response' in auth) {
      return auth.response;
    }

    if (method === 'GET' && pathname === '/me') {
      return Response.json({
        deviceId: auth.device.deviceId,
        name: auth.device.name,
      });
    }

    if (method === 'GET' && pathname === '/ws') {
      if (!env.SYNC_HUB) {
        return Response.json(
          { error: 'Durable Object binding (SYNC_HUB) is not configured' },
          { status: 503 },
        );
      }
      if (request.headers.get('Upgrade')?.toLowerCase() !== 'websocket') {
        return Response.json({ error: 'Expected WebSocket upgrade' }, { status: 426 });
      }
      const id = env.SYNC_HUB.idFromName('primary');
      const stub = env.SYNC_HUB.get(id);
      const headers = new Headers(request.headers);
      headers.set('X-Device-Id', auth.device.deviceId);
      return stub.fetch(new Request(request.url, { headers }));
    }

    if (method === 'GET' && pathname === '/changes') {
      return handleGetChanges(url, env);
    }

    if (method === 'GET' && pathname === '/notes') {
      return handleListNotes(url, env);
    }

    const assetMatch = pathname.match(ASSET_ROUTE_RE);
    if (assetMatch) {
      const noteId = safeDecodeURIComponent(assetMatch[1]);
      const assetKey = safeDecodeURIComponent(assetMatch[2]);
      if (noteId === null || assetKey === null) {
        return Response.json({ error: 'Invalid URL encoding' }, { status: 400 });
      }
      if (method === 'PUT') {
        return handlePutAsset(noteId, assetKey, request, env, auth.device);
      }
      if (method === 'GET') {
        return handleGetAsset(noteId, assetKey, env);
      }
      return Response.json({ error: 'Method Not Allowed' }, { status: 405 });
    }

    const noteMatch = pathname.match(NOTE_ROUTE_RE);
    if (noteMatch) {
      const noteId = safeDecodeURIComponent(noteMatch[1]);
      if (noteId === null) {
        return Response.json({ error: 'Invalid URL encoding' }, { status: 400 });
      }
      if (method === 'GET') {
        return handleGetNote(noteId, env);
      }
      if (method === 'PUT') {
        return handlePutNote(noteId, request, env, auth.device);
      }
      if (method === 'DELETE') {
        return handleDeleteNote(noteId, env, auth.device);
      }
      return Response.json({ error: 'Method Not Allowed' }, { status: 405 });
    }

    return Response.json({ error: 'Not Found' }, { status: 404 });
  },

  async scheduled(
    _controller: ScheduledController,
    env: Env,
    ctx: ExecutionContext,
  ): Promise<void> {
    ctx.waitUntil(runNightlyArchive(env));
  },
} satisfies ExportedHandler<Env>;
