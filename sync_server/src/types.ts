export interface Env {
  DB?: D1Database;
  NOTES_BUCKET?: R2Bucket;
}

export interface AuthenticatedDevice {
  deviceId: string;
  name: string;
}
