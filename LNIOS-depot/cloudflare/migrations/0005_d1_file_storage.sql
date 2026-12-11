ALTER TABLE files ADD COLUMN envelope TEXT;

CREATE TABLE IF NOT EXISTS release_files (
  version TEXT NOT NULL REFERENCES releases(version) ON DELETE CASCADE,
  path TEXT NOT NULL,
  content BLOB NOT NULL,
  PRIMARY KEY (version, path)
);
