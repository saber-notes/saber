export interface Env {
  DB?: D1Database;
  NOTES_BUCKET?: R2Bucket;
}

export default {
  async fetch(request: Request, _env: Env): Promise<Response> {
    const url = new URL(request.url);

    if (request.method === 'GET' && url.pathname === '/health') {
      return Response.json({
        ok: true,
        service: 'saber-sync-server',
        phase: 'scaffold',
      });
    }

    return Response.json(
      { error: 'Not Found' },
      { status: 404 },
    );
  },
} satisfies ExportedHandler<Env>;
