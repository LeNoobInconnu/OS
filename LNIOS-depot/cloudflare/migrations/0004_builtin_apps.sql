INSERT OR IGNORE INTO apps
  (id, name, description, version, category, min_os_version, download_url, sha256, enabled, updated_at)
VALUES
  ('calculator', 'Calculatrice', 'Calculatrice de base LNI OS.', '1.0', 'Utilitaires', '1',
   'https://raw.githubusercontent.com/LeNoobInconnu/OS/main/LNIOS-depot/apps/calculator.lua',
   '99a1db072359e5f42f46e8fde4b139fcbd0145198f5485177917662ea40734f8', 1, 0);
