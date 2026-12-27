-- Initial D1 schema for saber-sync-server (Phase 1 MVP)
-- Supports:
-- - Immutable note_id with mutable path (rename/move safe)
-- - Multi-file notes (note.sbn2 + assets .0/.1/... + preview .p)
-- - Global monotonic cursor for offline catch-up (GET /changes?since=<cursor>)
-- - Per-device hashed tokens with revocation
-- - Stroke-level tombstones for merge/GC

CREATE TABLE IF NOT EXISTS devices (
  device_id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  token_hash TEXT NOT NULL UNIQUE, -- SHA-256 hex digest of bearer token
  created_at INTEGER NOT NULL,     -- Unix epoch ms
  revoked_at INTEGER               -- NULL while active
);

CREATE TABLE IF NOT EXISTS notes (
  note_id TEXT PRIMARY KEY,        -- Immutable UUID
  path TEXT NOT NULL,              -- Relative logical path (e.g. /math/lecture1.sbn2)
  version INTEGER NOT NULL DEFAULT 1,
  storage_tier TEXT NOT NULL DEFAULT 'r2'
    CHECK (storage_tier IN ('r2', 'r2_and_drive', 'drive', 'deleted')),
  drive_file_id TEXT,
  drive_archived_at INTEGER,       -- Set once Drive upload + verification succeed
  updated_by_device TEXT,
  updated_at INTEGER NOT NULL,     -- Unix epoch ms
  deleted_at INTEGER,              -- NULL unless deleted
  FOREIGN KEY (updated_by_device) REFERENCES devices(device_id)
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_notes_active_path
  ON notes(path) WHERE deleted_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_notes_updated_at ON notes(updated_at);
CREATE INDEX IF NOT EXISTS idx_notes_storage_tier ON notes(storage_tier);

CREATE TABLE IF NOT EXISTS note_assets (
  note_id TEXT NOT NULL,
  asset_key TEXT NOT NULL,         -- e.g. 'main', '0', '1', 'p'
  r2_key TEXT NOT NULL,
  size_bytes INTEGER NOT NULL,
  sha256 TEXT NOT NULL,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (note_id, asset_key),
  FOREIGN KEY (note_id) REFERENCES notes(note_id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS changes (
  cursor INTEGER PRIMARY KEY AUTOINCREMENT,
  note_id TEXT NOT NULL,
  change_type TEXT NOT NULL CHECK (change_type IN ('upsert', 'rename', 'delete')),
  version INTEGER NOT NULL,
  device_id TEXT,
  created_at INTEGER NOT NULL,
  FOREIGN KEY (note_id) REFERENCES notes(note_id),
  FOREIGN KEY (device_id) REFERENCES devices(device_id)
);

CREATE INDEX IF NOT EXISTS idx_changes_note_id ON changes(note_id);

CREATE TABLE IF NOT EXISTS stroke_tombstones (
  note_id TEXT NOT NULL,
  stroke_id TEXT NOT NULL,
  device_id TEXT,
  deleted_at INTEGER NOT NULL,
  PRIMARY KEY (note_id, stroke_id),
  FOREIGN KEY (note_id) REFERENCES notes(note_id) ON DELETE CASCADE,
  FOREIGN KEY (device_id) REFERENCES devices(device_id)
);

CREATE INDEX IF NOT EXISTS idx_stroke_tombstones_deleted_at ON stroke_tombstones(deleted_at);
