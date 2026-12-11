CREATE TABLE IF NOT EXISTS licenses (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  license_key TEXT NOT NULL UNIQUE,
  owner TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'disabled')),
  machine_id TEXT,
  version TEXT,
  created_at TEXT NOT NULL,
  activated_at TEXT
);

ALTER TABLE users ADD COLUMN display_name TEXT NOT NULL DEFAULT '';
ALTER TABLE users ADD COLUMN license_key TEXT;

CREATE UNIQUE INDEX users_license_key_unique
  ON users(license_key) WHERE license_key IS NOT NULL;
CREATE INDEX licenses_status_index ON licenses(status);
CREATE INDEX licenses_activated_at_index ON licenses(activated_at);

CREATE TABLE IF NOT EXISTS apps (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  version TEXT NOT NULL,
  category TEXT NOT NULL DEFAULT 'Applications',
  min_os_version TEXT NOT NULL DEFAULT '1',
  download_url TEXT NOT NULL,
  sha256 TEXT NOT NULL,
  enabled INTEGER NOT NULL DEFAULT 1,
  updated_at INTEGER NOT NULL
);

CREATE INDEX apps_enabled_name_index ON apps(enabled, name);
