const MAX_MESSAGE_BYTES = 256 * 1024;
const ALLOWED_EVENT_TYPES = new Set([
  'stroke_add',
  'stroke_delete',
  'note_updated',
]);

interface IncomingWsMessage {
  type?: unknown;
  noteId?: unknown;
  [key: string]: unknown;
}

/**
 * Single Durable Object hub for real-time note/stroke broadcasts.
 * Uses the WebSocket Hibernation API so idle connections incur minimal duration cost.
 */
export class SyncHub {
  constructor(private readonly ctx: DurableObjectState) {}

  async fetch(request: Request): Promise<Response> {
    if (request.headers.get('Upgrade')?.toLowerCase() !== 'websocket') {
      return Response.json({ error: 'Expected WebSocket upgrade' }, { status: 426 });
    }

    const deviceId = request.headers.get('X-Device-Id') ?? 'unknown';
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);

    // Tag the hibernated socket with its authenticated deviceId.
    this.ctx.acceptWebSocket(server, [deviceId]);

    return new Response(null, {
      status: 101,
      webSocket: client,
    });
  }

  async webSocketMessage(ws: WebSocket, message: string | ArrayBuffer): Promise<void> {
    if (typeof message !== 'string') {
      ws.send(JSON.stringify({ type: 'error', error: 'Text JSON messages only' }));
      return;
    }

    if (new TextEncoder().encode(message).byteLength > MAX_MESSAGE_BYTES) {
      ws.send(JSON.stringify({ type: 'error', error: 'Message too large' }));
      return;
    }

    let parsed: IncomingWsMessage;
    try {
      parsed = JSON.parse(message) as IncomingWsMessage;
    } catch {
      ws.send(JSON.stringify({ type: 'error', error: 'Invalid JSON' }));
      return;
    }

    if (parsed.type === 'ping') {
      ws.send(JSON.stringify({ type: 'pong', ts: Date.now() }));
      return;
    }

    if (typeof parsed.type !== 'string' || !ALLOWED_EVENT_TYPES.has(parsed.type)) {
      ws.send(JSON.stringify({ type: 'error', error: 'Unsupported event type' }));
      return;
    }

    if (typeof parsed.noteId !== 'string' || parsed.noteId.length === 0) {
      ws.send(JSON.stringify({ type: 'error', error: 'Missing noteId' }));
      return;
    }

    const senderTags = this.ctx.getTags(ws);
    const senderDeviceId = senderTags[0] ?? 'unknown';

    const outbound = JSON.stringify({
      ...parsed,
      senderDeviceId,
      serverTs: Date.now(),
    });

    // Fan out to all other connected devices (skip echoing back to sender).
    for (const peer of this.ctx.getWebSockets()) {
      if (peer === ws) continue;
      try {
        peer.send(outbound);
      } catch {
        try {
          peer.close(1011, 'Send failed');
        } catch {
          // Socket already closed
        }
      }
    }
  }

  async webSocketClose(ws: WebSocket, code: number, reason: string): Promise<void> {
    try {
      ws.close(code, reason);
    } catch {
      // Already closed
    }
  }

  async webSocketError(ws: WebSocket): Promise<void> {
    try {
      ws.close(1011, 'WebSocket error');
    } catch {
      // Already closed
    }
  }
}
