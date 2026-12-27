export interface Env {
  DB?: D1Database;
  NOTES_BUCKET?: R2Bucket;
  SYNC_HUB?: DurableObjectNamespace;
}

export interface AuthenticatedDevice {
  deviceId: string;
  name: string;
}
