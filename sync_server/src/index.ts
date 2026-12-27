import { authenticateDevice } from './auth';
import type { Env } from './types';

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);

    // Public health check
    if (request.method === 'GET' && url.pathname === '/health') {
      return Response.json({
        ok: true,
        service: 'saber-sync-server',
        phase: 'phase1-auth',
      });
    }

    // All other routes require a valid, non-revoked device bearer token
    const auth = await authenticateDevice(request, env);
    if ('response' in auth) {
      return auth.response;
    }

    if (request.method === 'GET' && url.pathname === '/me') {
      return Response.json({
        deviceId: auth.device.deviceId,
        name: auth.device.name,
      });
    }

    return Response.json({ error: 'Not Found' }, { status: 404 });
  },
} satisfies ExportedHandler<Env>;
