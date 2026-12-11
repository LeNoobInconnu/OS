-- Run once on databases created with the earlier schema.
-- Existing sessions are invalidated because they are not linked to a device.
DELETE FROM sessions;
ALTER TABLE sessions ADD COLUMN device_id TEXT NOT NULL DEFAULT '';

CREATE TABLE IF NOT EXISTS devices (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  device_id TEXT NOT NULL,
  label TEXT NOT NULL,
  first_seen INTEGER NOT NULL,
  last_seen INTEGER NOT NULL,
  revoked_at INTEGER,
  PRIMARY KEY (user_id, device_id)
);
