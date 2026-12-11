const PASSWORD_ITERATIONS = 310000;
const SESSION_LIFETIME = 30 * 24 * 60 * 60 * 1000;
const MAX_FILE_BYTES = 524288;
const MAX_JSON_BYTES = 5 * 1024 * 1024;
const MAX_ACCOUNT_BYTES = 50 * 1024 * 1024;
const RELEASE_PATHS = new Set([
  "main.lua",
  "install.lua",
  "README.txt",
  "system/config.lua",
  "system/gui.lua",
  "system/license.lua",
  "system/account.lua",
  "system/store.lua",
  "system/update-runner.lua",
  "system/cloud.lua",
  "system/crypto.lua",
  "system/json.lua",
  "system/remote.lua",
  "system/cloud-config.lua",
  "apis/system.lua",
  "apps/calculator.lua",
  "storeapps/notepad/manifest.lua",
  "storeapps/notepad/main.lua"
]);

function jsonResponse(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Access-Control-Allow-Origin": "*",
      "Access-Control-Allow-Headers": "Authorization, Content-Type",
      "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
      "Cache-Control": "no-store"
    }
  });
}

function ok(data = {}) {
  return jsonResponse({ok: true, data});
}

function fail(error) {
  return jsonResponse({ok: false, error});
}

function apiOk(data = {}) {
  return jsonResponse({success: true, data});
}

function apiFail(error, status = 400) {
  return jsonResponse({success: false, error}, status);
}

function randomBytes(length) {
  return crypto.getRandomValues(new Uint8Array(length));
}

function base64(bytes) {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary);
}

function fromBase64(value) {
  if (typeof value !== "string" || !/^[A-Za-z0-9+/]*={0,2}$/.test(value)) {
    throw new Error("Base64 invalide.");
  }
  const binary = atob(value);
  return Uint8Array.from(binary, character => character.charCodeAt(0));
}

function hex(bytes) {
  return Array.from(bytes, byte => byte.toString(16).padStart(2, "0")).join("");
}

function equalConstantTime(left, right) {
  if (typeof left !== "string" || typeof right !== "string" || left.length !== right.length) return false;
  let difference = 0;
  for (let index = 0; index < left.length; index++) {
    difference |= left.charCodeAt(index) ^ right.charCodeAt(index);
  }
  return difference === 0;
}

async function sha256(value) {
  const bytes = typeof value === "string" ? new TextEncoder().encode(value) : value;
  return hex(new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)));
}

async function readJson(request) {
  const length = Number(request.headers.get("Content-Length") || 0);
  if (length > MAX_JSON_BYTES) throw new Error("Requête trop volumineuse.");
  const text = await request.text();
  if (text.length > MAX_JSON_BYTES) throw new Error("Requête trop volumineuse.");
  let result;
  try {
    result = JSON.parse(text);
  } catch {
    throw new SyntaxError("JSON invalide.");
  }
  if (!result || typeof result !== "object" || Array.isArray(result)) {
    throw new Error("Objet JSON attendu.");
  }
  return result;
}

function validUsername(value) {
  return typeof value === "string" && /^[a-z0-9_-]{3,32}$/.test(value.toLowerCase());
}

function validPath(value) {
  if (typeof value !== "string" || value.length < 1 || value.length > 240
    || value.startsWith("/") || value.includes("\\") || /[\u0000-\u001f]/.test(value)
    || value.split("/").some(part => !part || part === "." || part === "..")) {
    return false;
  }
  return true;
}

function stableJson(value) {
  if (Array.isArray(value)) return `[${value.map(stableJson).join(",")}]`;
  if (value && typeof value === "object") {
    return `{${Object.keys(value).sort().map(key =>
      `${JSON.stringify(key)}:${stableJson(value[key])}`).join(",")}}`;
  }
  return JSON.stringify(value);
}

function derInteger(bytes) {
  let first = 0;
  while (first < bytes.length - 1 && bytes[first] === 0) first++;
  let value = bytes.slice(first);
  if (value[0] & 0x80) value = Uint8Array.from([0, ...value]);
  return Uint8Array.from([0x02, value.length, ...value]);
}

function ecdsaDer(signature) {
  const half = signature.length / 2;
  const r = derInteger(signature.slice(0, half));
  const s = derInteger(signature.slice(half));
  const sequence = Uint8Array.from([...r, ...s]);
  return Uint8Array.from([0x30, sequence.length, ...sequence]);
}

function adminAuthorized(request, env) {
  const expected = `Bearer ${env.ADMIN_TOKEN || ""}`;
  const actual = request.headers.get("Authorization") || "";
  if (!env.ADMIN_TOKEN || actual.length !== expected.length) return false;
  let difference = 0;
  for (let index = 0; index < actual.length; index++) {
    difference |= actual.charCodeAt(index) ^ expected.charCodeAt(index);
  }
  return difference === 0;
}

async function passwordHash(password, salt) {
  const material = await crypto.subtle.importKey("raw", new TextEncoder().encode(password),
    "PBKDF2", false, ["deriveBits"]);
  const bits = await crypto.subtle.deriveBits({
    name: "PBKDF2",
    hash: "SHA-256",
    salt: fromBase64(salt),
    iterations: PASSWORD_ITERATIONS
  }, material, 256);
  return base64(new Uint8Array(bits));
}

async function newSession(env, userId, deviceId) {
  const token = base64(randomBytes(32)).replace(/[+/=]/g, character =>
    character === "+" ? "-" : character === "/" ? "_" : "");
  const now = Date.now();
  await env.DB.prepare("DELETE FROM sessions WHERE expires_at <= ?").bind(now).run();
  const result = await env.DB.prepare(
    "INSERT INTO sessions (token_hash, user_id, device_id, expires_at, created_at) SELECT ?, ?, ?, ?, ? WHERE EXISTS (SELECT 1 FROM devices WHERE user_id = ? AND device_id = ? AND revoked_at IS NULL)"
  ).bind(await sha256(token), userId, deviceId, now + SESSION_LIFETIME, now, userId, deviceId).run();
  if (!result.meta?.changes) return null;
  return token;
}

async function authenticatedUser(request, env) {
  const match = /^Bearer ([A-Za-z0-9_-]+)$/.exec(request.headers.get("Authorization") || "");
  if (!match) return null;
  const row = await env.DB.prepare(
    "SELECT users.id, users.username, sessions.device_id FROM sessions JOIN users ON users.id = sessions.user_id JOIN devices ON devices.user_id = users.id AND devices.device_id = sessions.device_id LEFT JOIN licenses ON licenses.license_key = users.license_key WHERE sessions.token_hash = ? AND sessions.expires_at > ? AND devices.revoked_at IS NULL AND (users.license_key IS NULL OR (licenses.status = 'active' AND licenses.machine_id = sessions.device_id))"
  ).bind(await sha256(match[1]), Date.now()).first();
  return row || null;
}

function validDevice(body) {
  return typeof body.deviceId === "string" && /^[0-9A-F]{64}$/.test(body.deviceId)
    && typeof body.deviceName === "string" && /^PC-[0-9A-F]{8}$/.test(body.deviceName);
}

async function touchDevice(env, userId, deviceId, label) {
  const now = Date.now();
  const result = await env.DB.prepare(
    "INSERT INTO devices (user_id, device_id, label, first_seen, last_seen) VALUES (?, ?, ?, ?, ?) ON CONFLICT(user_id, device_id) DO UPDATE SET label = excluded.label, last_seen = excluded.last_seen WHERE devices.revoked_at IS NULL"
  ).bind(userId, deviceId, label, now, now).run();
  return !!result.meta?.changes;
}

async function rateLimited(request, env, username) {
  const address = request.headers.get("CF-Connecting-IP") || "unknown";
  const key = await sha256(`${address}\0${username}`);
  const now = Date.now();
  const existing = await env.DB.prepare(
    "SELECT window_started, count FROM login_attempts WHERE attempt_key = ?"
  ).bind(key).first();
  if (existing && now - existing.window_started < 15 * 60 * 1000 && existing.count >= 10) return true;
  if (!existing || now - existing.window_started >= 15 * 60 * 1000) {
    await env.DB.prepare(
      "INSERT INTO login_attempts (attempt_key, window_started, count) VALUES (?, ?, 1) ON CONFLICT(attempt_key) DO UPDATE SET window_started = excluded.window_started, count = 1"
    ).bind(key, now).run();
  } else {
    await env.DB.prepare(
      "UPDATE login_attempts SET count = count + 1 WHERE attempt_key = ?"
    ).bind(key).run();
  }
  return false;
}

async function createInvite(request, env) {
  if (!adminAuthorized(request, env)) return fail("Accès administrateur refusé.");
  const code = `LNIOS-${base64(randomBytes(24)).replace(/[+/=]/g, "A")}`;
  await env.DB.prepare(
    "INSERT INTO invites (code_hash, expires_at) VALUES (?, ?)"
  ).bind(await sha256(code), Date.now() + 24 * 60 * 60 * 1000).run();
  return ok({code, expiresInSeconds: 86400});
}

async function register(request, env) {
  const body = await readJson(request);
  const username = typeof body.username === "string" ? body.username.toLowerCase() : "";
  const password = body.password;
  const code = body.inviteCode;
  if (!validDevice(body)) return fail("Identifiant ou nom du PC invalide.");
  if (!validUsername(username)) return fail("Le nom doit contenir 3 à 32 lettres, chiffres, _ ou -.");
  if (typeof password !== "string" || password.length < 12 || password.length > 256) {
    return fail("Le mot de passe doit contenir entre 12 et 256 caractères.");
  }
  if (typeof code !== "string" || code.length < 12 || code.length > 64) return fail("Code d'invitation invalide.");
  const invite = await env.DB.prepare(
    "SELECT code_hash FROM invites WHERE code_hash = ? AND redeemed_at IS NULL AND expires_at > ?"
  ).bind(await sha256(code), Date.now()).first();
  if (!invite) return fail("Code d'invitation expiré ou déjà utilisé.");
  if (await env.DB.prepare("SELECT id FROM users WHERE username = ?").bind(username).first()) {
    return fail("Ce nom de compte est déjà utilisé.");
  }
  const userId = crypto.randomUUID();
  const passwordSalt = base64(randomBytes(16));
  const fileSalt = base64(randomBytes(16));
  const verifier = await passwordHash(password, passwordSalt);
  const now = Date.now();
  try {
    const results = await env.DB.batch([
      env.DB.prepare(
        "UPDATE invites SET redeemed_at = ? WHERE code_hash = ? AND redeemed_at IS NULL AND expires_at > ?"
      ).bind(now, invite.code_hash, now),
      env.DB.prepare(
        "INSERT INTO users (id, username, password_salt, password_hash, file_salt, created_at) SELECT ?, ?, ?, ?, ?, ? WHERE EXISTS (SELECT 1 FROM invites WHERE code_hash = ? AND redeemed_at = ?)"
      ).bind(userId, username, passwordSalt, verifier, fileSalt, now, invite.code_hash, now)
    ]);
    if (!results[0].meta?.changes || !results[1].meta?.changes) return fail("Code utilisé ou compte déjà existant.");
  } catch {
    console.error("Account registration failed.");
    return fail("Création du compte impossible ; vérifie le code et réessaie.");
  }
  const deviceAdded = await touchDevice(env, userId, body.deviceId, body.deviceName);
  if (!deviceAdded) return fail("Impossible d'enregistrer ce PC.");
  const token = await newSession(env, userId, body.deviceId);
  if (!token) return fail("Ce PC a été retiré du compte.");
  return ok({
    token,
    username,
    fileSalt,
    deviceId: body.deviceId,
    deviceName: body.deviceName
  });
}

async function login(request, env) {
  const body = await readJson(request);
  const username = typeof body.username === "string" ? body.username.toLowerCase() : "";
  const password = body.password;
  if (!validUsername(username) || typeof password !== "string" || password.length > 256
    || !validDevice(body)) {
    return fail("Identifiants invalides.");
  }
  if (await rateLimited(request, env, username)) return fail("Trop de tentatives. Réessaie dans 15 minutes.");
  const user = await env.DB.prepare(
    "SELECT id, username, password_salt, password_hash, file_salt, license_key FROM users WHERE username = ?"
  ).bind(username).first();
  const salt = user?.password_salt || base64(new Uint8Array(16));
  const calculated = await passwordHash(password, salt);
  if (!user || !equalConstantTime(calculated, user.password_hash)) {
    return fail("Nom de compte ou mot de passe incorrect.");
  }
  if (user.license_key) {
    const license = await findLicense(env, user.license_key);
    if (!license || license.status !== "active" || license.machine_id !== body.deviceId) {
      return fail("Licence inactive ou liée à un autre ordinateur.");
    }
  }
  if (!await touchDevice(env, user.id, body.deviceId, body.deviceName)) {
    return fail("Ce PC a été retiré du compte. Réactive-le depuis un autre appareil.");
  }
  await env.DB.prepare("DELETE FROM login_attempts WHERE attempt_key = ?")
    .bind(await sha256(`${request.headers.get("CF-Connecting-IP") || "unknown"}\0${username}`)).run();
  const token = await newSession(env, user.id, body.deviceId);
  if (!token) return fail("Ce PC a été retiré du compte.");
  return ok({
    token,
    username: user.username,
    fileSalt: user.file_salt,
    deviceId: body.deviceId,
    deviceName: body.deviceName
  });
}

async function listDevices(user, env) {
  const result = await env.DB.prepare(
    "SELECT device_id AS id, label, first_seen AS firstSeen, last_seen AS lastSeen, revoked_at AS revokedAt FROM devices WHERE user_id = ? ORDER BY last_seen DESC"
  ).bind(user.id).all();
  return ok({
    items: result.results.map(device => ({...device, current: device.id === user.device_id}))
  });
}

async function updateDevice(request, user, env, restore) {
  const body = await readJson(request);
  if (typeof body.deviceId !== "string" || !/^[0-9A-F]{64}$/.test(body.deviceId)) {
    return fail("Identifiant du PC invalide.");
  }
  if (body.deviceId === user.device_id) return fail("Tu ne peux pas retirer ou réactiver le PC utilisé.");
  const result = await env.DB.prepare(
    restore
      ? "UPDATE devices SET revoked_at = NULL, last_seen = ? WHERE user_id = ? AND device_id = ? AND revoked_at IS NOT NULL"
      : "UPDATE devices SET revoked_at = ? WHERE user_id = ? AND device_id = ? AND revoked_at IS NULL"
  ).bind(Date.now(), user.id, body.deviceId).run();
  if (!result.meta?.changes) return fail("PC introuvable ou état déjà modifié.");
  if (!restore) {
    await env.DB.prepare("DELETE FROM sessions WHERE user_id = ? AND device_id = ?")
      .bind(user.id, body.deviceId).run();
  }
  return ok({deviceId: body.deviceId, restored: restore});
}

async function listFiles(user, env) {
  const result = await env.DB.prepare(
    "SELECT path, version, digest, updated_at AS updatedAt FROM files WHERE user_id = ? ORDER BY path LIMIT 2000"
  ).bind(user.id).all();
  return ok({items: result.results});
}

async function getFile(request, user, env) {
  const body = await readJson(request);
  if (!validPath(body.path)) return fail("Chemin de fichier invalide.");
  const metadata = await env.DB.prepare(
    "SELECT path, version, digest, envelope FROM files WHERE user_id = ? AND path = ?"
  ).bind(user.id, body.path).first();
  if (!metadata) return fail("Fichier cloud introuvable.");
  if (!metadata.envelope) return fail("Fichier ancien absent de la base D1; il doit être réimporté.");
  let envelope;
  try {
    envelope = JSON.parse(metadata.envelope);
  } catch {
    return fail("Enveloppe de fichier cloud invalide.");
  }
  return ok({
    path: metadata.path,
    version: metadata.version,
    digest: metadata.digest,
    envelope
  });
}

async function putFile(request, user, env) {
  const body = await readJson(request);
  if (!validPath(body.path)) return fail("Chemin de fichier invalide.");
  if (typeof body.digest !== "string" || !/^[A-Za-z0-9+/]{40,48}={0,2}$/.test(body.digest)) {
    return fail("Empreinte de fichier invalide.");
  }
  const envelope = body.envelope;
  if (!envelope || envelope.version !== 1 || typeof envelope.iv !== "string"
    || typeof envelope.payload !== "string" || typeof envelope.tag !== "string") {
    return fail("Enveloppe chiffrée invalide.");
  }
  const payload = fromBase64(envelope.payload);
  if (payload.byteLength > MAX_FILE_BYTES + 32) return fail("Fichier trop volumineux.");
  if (fromBase64(envelope.iv).byteLength !== 16 || fromBase64(envelope.tag).byteLength !== 32) {
    return fail("Paramètres de chiffrement invalides.");
  }
  const current = await env.DB.prepare(
    "SELECT version, size FROM files WHERE user_id = ? AND path = ?"
  ).bind(user.id, body.path).first();
  const expected = body.expectedVersion;
  if (current ? expected !== current.version : expected !== null) {
    return fail("Conflit de synchronisation ; actualise le fichier.");
  }
  const version = current ? current.version + 1 : 1;
  const usage = await env.DB.prepare(
    "SELECT COALESCE(SUM(size), 0) AS total, COUNT(*) AS count FROM files WHERE user_id = ?"
  ).bind(user.id).first();
  if ((!current && usage.count >= 2000)
    || usage.total - (current?.size || 0) + payload.byteLength > MAX_ACCOUNT_BYTES) {
    return fail("Quota cloud atteinte.");
  }
  const serializedEnvelope = JSON.stringify(envelope);
  let result;
  if (current) {
    result = await env.DB.prepare(
      "UPDATE files SET version = ?, digest = ?, object_key = '', size = ?, envelope = ?, updated_at = ? WHERE user_id = ? AND path = ? AND version = ?"
    ).bind(version, body.digest, payload.byteLength, serializedEnvelope, Date.now(),
      user.id, body.path, current.version).run();
  } else {
    result = await env.DB.prepare(
      "INSERT OR IGNORE INTO files (user_id, path, version, digest, object_key, size, envelope, updated_at) VALUES (?, ?, 1, ?, '', ?, ?, ?)"
    ).bind(user.id, body.path, body.digest, payload.byteLength, serializedEnvelope, Date.now()).run();
  }
  if (!result.meta?.changes) {
    return fail("Conflit de synchronisation ; actualise le fichier.");
  }
  return ok({path: body.path, version});
}

async function signManifest(env, manifest) {
  if (!env.RELEASE_PRIVATE_KEY) throw new Error("Clé de signature de publication non configurée.");
  const privateKey = await crypto.subtle.importKey("pkcs8", fromBase64(env.RELEASE_PRIVATE_KEY),
    {name: "ECDSA", namedCurve: "P-256"}, false, ["sign"]);
  const signature = new Uint8Array(await crypto.subtle.sign(
    {name: "ECDSA", hash: "SHA-256"}, privateKey, new TextEncoder().encode(stableJson(manifest))
  ));
  return base64(ecdsaDer(signature));
}

async function currentManifest(env) {
  const row = await env.DB.prepare(
    "SELECT manifest, signature FROM releases WHERE is_current = 1 ORDER BY published_at DESC LIMIT 1"
  ).first();
  if (!row) return null;
  return {manifest: JSON.parse(row.manifest), signature: row.signature};
}

async function publishRelease(request, env) {
  if (!adminAuthorized(request, env)) return fail("Accès administrateur refusé.");
  const body = await readJson(request);
  if (typeof body.version !== "string" || !/^[0-9][0-9A-Za-z.-]{0,31}$/.test(body.version)
    || !body.artifacts || typeof body.artifacts !== "object") {
    return fail("Publication de version invalide.");
  }
  const files = {};
  const artifacts = [];
  for (const path of RELEASE_PATHS) {
    const encoded = body.artifacts[path];
    if (typeof encoded !== "string") return fail(`Fichier de version manquant : ${path}`);
    const bytes = fromBase64(encoded);
    if (!bytes.byteLength || bytes.byteLength > MAX_FILE_BYTES) return fail(`Taille invalide : ${path}`);
    files[path] = await sha256(bytes);
    artifacts.push({path, bytes});
  }
  const manifest = {version: body.version, files};
  const signature = await signManifest(env, manifest);
  const statements = [
    env.DB.prepare("UPDATE releases SET is_current = 0 WHERE is_current = 1"),
    env.DB.prepare(
      "INSERT INTO releases (version, manifest, signature, published_at, is_current) VALUES (?, ?, ?, ?, 1) ON CONFLICT(version) DO UPDATE SET manifest = excluded.manifest, signature = excluded.signature, published_at = excluded.published_at, is_current = 1"
    ).bind(body.version, stableJson(manifest), signature, Date.now())
  ];
  for (const artifact of artifacts) {
    statements.push(env.DB.prepare(
      "INSERT OR REPLACE INTO release_files (version, path, content) VALUES (?, ?, ?)"
    ).bind(body.version, artifact.path, artifact.bytes));
  }
  await env.DB.batch(statements);
  return ok({manifest, signature});
}

async function releaseFile(request, env) {
  const url = new URL(request.url);
  const path = url.searchParams.get("path");
  if (!validPath(path)) return fail("Chemin de fichier invalide.");
  const current = await currentManifest(env);
  if (!current || !current.manifest.files[path]) return fail("Fichier absent de la version publiée.");
  const artifact = await env.DB.prepare(
    "SELECT content FROM release_files WHERE version = ? AND path = ?"
  ).bind(current.manifest.version, path).first();
  if (!artifact) return fail("Fichier publié manquant.");
  return new Response(artifact.content, {
    status: 200,
    headers: {"Content-Type": "application/octet-stream", "Cache-Control": "no-store"}
  });
}

const LICENSE_PATTERN = /^LNI-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$/;

function validLicenseKey(value) {
  return typeof value === "string" && LICENSE_PATTERN.test(value.toUpperCase());
}

function validMachineId(value) {
  return typeof value === "string" && /^[0-9A-F]{64}$/.test(value);
}

function validOsVersion(value) {
  return typeof value === "string" && /^[0-9][0-9A-Za-z.-]{0,31}$/.test(value);
}

function validDisplayName(value) {
  return typeof value === "string" && value.trim().length > 0
    && value.length <= 64 && !/[\u0000-\u001f]/.test(value);
}

async function findLicense(env, licenseKey) {
  if (!validLicenseKey(licenseKey)) return null;
  return env.DB.prepare(
    "SELECT id, license_key, owner, status, machine_id, version, created_at, activated_at FROM licenses WHERE license_key = ?"
  ).bind(licenseKey.toUpperCase()).first();
}

async function verifyLicense(request, env, activate) {
  const body = await readJson(request);
  const key = typeof body.licenseKey === "string" ? body.licenseKey.toUpperCase() : "";
  if (!validLicenseKey(key) || !validMachineId(body.machineId) || !validOsVersion(body.version)) {
    return apiFail("Licence, identifiant matériel ou version invalide.");
  }
  const license = await findLicense(env, key);
  if (!license || license.status !== "active") return apiFail("Licence inexistante ou désactivée.", 403);
  if (activate) {
    const now = new Date().toISOString();
    const result = await env.DB.prepare(
      "UPDATE licenses SET machine_id = ?, version = ?, activated_at = COALESCE(activated_at, ?) WHERE license_key = ? AND status = 'active' AND (machine_id IS NULL OR machine_id = ?)"
    ).bind(body.machineId, body.version, now, key, body.machineId).run();
    if (!result.meta?.changes) return apiFail("Licence déjà liée à un autre ordinateur.", 403);
  } else if (license.machine_id !== body.machineId) {
    return apiFail("Licence non activée sur cet ordinateur.", 403);
  }
  const current = await findLicense(env, key);
  return apiOk({
    valid: true,
    licenseKey: current.license_key,
    owner: current.owner,
    version: current.version,
    activatedAt: current.activated_at
  });
}

async function registerLicensedUser(request, env) {
  const body = await readJson(request);
  const username = typeof body.username === "string" ? body.username.toLowerCase() : "";
  const displayName = typeof body.displayName === "string" ? body.displayName.trim() : "";
  const password = body.password;
  const licenseKey = typeof body.licenseKey === "string" ? body.licenseKey.toUpperCase() : "";
  if (!validUsername(username)) return apiFail("Le nom doit contenir 3 à 32 lettres, chiffres, _ ou -.");
  if (!validDisplayName(displayName)) return apiFail("Nom affiché invalide.");
  if (typeof password !== "string" || password.length < 12 || password.length > 256) {
    return apiFail("Le mot de passe doit contenir entre 12 et 256 caractères.");
  }
  if (!validLicenseKey(licenseKey) || !validMachineId(body.machineId) || !validOsVersion(body.version)) {
    return apiFail("Licence, identifiant matériel ou version invalide.");
  }
  if (await rateLimited(request, env, username)) {
    return apiFail("Trop de tentatives. Réessaie dans 15 minutes.", 429);
  }
  const license = await findLicense(env, licenseKey);
  if (!license || license.status !== "active" || license.machine_id !== body.machineId) {
    return apiFail("La licence n'est pas activée sur cet ordinateur.", 403);
  }
  const existingLicensedUser = await env.DB.prepare(
    "SELECT id, username, display_name, password_salt, password_hash, file_salt FROM users WHERE license_key = ?"
  ).bind(licenseKey).first();
  if (existingLicensedUser) {
    const verifier = await passwordHash(password, existingLicensedUser.password_salt);
    if (existingLicensedUser.username !== username
      || !equalConstantTime(verifier, existingLicensedUser.password_hash)) {
      return apiFail("Cette licence possède déjà un autre compte.");
    }
    const deviceName = `PC-${body.machineId.slice(0, 8)}`;
    if (!await touchDevice(env, existingLicensedUser.id, body.machineId, deviceName)) {
      return apiFail("Cet ordinateur a été retiré du compte.", 403);
    }
    const token = await newSession(env, existingLicensedUser.id, body.machineId);
    if (!token) return apiFail("Impossible d'ouvrir une session pour cet ordinateur.", 403);
    return apiOk({
      token, username, displayName: existingLicensedUser.display_name,
      fileSalt: existingLicensedUser.file_salt, licenseKey,
      machineId: body.machineId, deviceName
    });
  }
  if (await env.DB.prepare("SELECT id FROM users WHERE username = ?").bind(username).first()) {
    return apiFail("Ce nom de compte est déjà utilisé.", 409);
  }
  const userId = crypto.randomUUID();
  const passwordSalt = base64(randomBytes(16));
  const fileSalt = base64(randomBytes(16));
  const verifier = await passwordHash(password, passwordSalt);
  const now = Date.now();
  const deviceName = `PC-${body.machineId.slice(0, 8)}`;
  try {
    await env.DB.batch([
      env.DB.prepare(
        "INSERT INTO users (id, username, display_name, password_salt, password_hash, file_salt, license_key, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)"
      ).bind(userId, username, displayName, passwordSalt, verifier, fileSalt, licenseKey, now),
      env.DB.prepare(
        "INSERT INTO devices (user_id, device_id, label, first_seen, last_seen) VALUES (?, ?, ?, ?, ?)"
      ).bind(userId, body.machineId, deviceName, now, now)
    ]);
  } catch (error) {
    console.error("Licensed account registration failed:", error);
    return apiFail("Création du compte impossible; vérifie la licence et réessaie.", 409);
  }
  const token = await newSession(env, userId, body.machineId);
  if (!token) return apiFail("Impossible d'ouvrir une session pour cet ordinateur.", 403);
  await env.DB.prepare("DELETE FROM login_attempts WHERE attempt_key = ?")
    .bind(await sha256(`${request.headers.get("CF-Connecting-IP") || "unknown"}\0${username}`)).run();
  return apiOk({
    token, username, displayName, fileSalt, licenseKey,
    machineId: body.machineId, deviceName
  });
}

async function loginLicensedUser(request, env) {
  const body = await readJson(request);
  const username = typeof body.username === "string" ? body.username.toLowerCase() : "";
  const licenseKey = typeof body.licenseKey === "string" ? body.licenseKey.toUpperCase() : "";
  const password = body.password;
  if (!validUsername(username) || typeof password !== "string" || password.length > 256
    || !validLicenseKey(licenseKey) || !validMachineId(body.machineId) || !validOsVersion(body.version)) {
    return apiFail("Identifiants invalides.");
  }
  if (await rateLimited(request, env, username)) {
    return apiFail("Trop de tentatives. Réessaie dans 15 minutes.", 429);
  }
  const license = await findLicense(env, licenseKey);
  if (!license || license.status !== "active" || license.machine_id !== body.machineId) {
    return apiFail("Licence inexistante, désactivée ou liée à un autre ordinateur.", 403);
  }
  const user = await env.DB.prepare(
    "SELECT id, username, display_name, password_salt, password_hash, file_salt FROM users WHERE username = ? AND license_key = ?"
  ).bind(username, licenseKey).first();
  const salt = user?.password_salt || base64(new Uint8Array(16));
  const calculated = await passwordHash(password, salt);
  if (!user || !equalConstantTime(calculated, user.password_hash)) {
    return apiFail("Nom de compte ou mot de passe incorrect.", 401);
  }
  const deviceName = `PC-${body.machineId.slice(0, 8)}`;
  if (!await touchDevice(env, user.id, body.machineId, deviceName)) {
    return apiFail("Cet ordinateur a été retiré du compte.", 403);
  }
  await env.DB.prepare("DELETE FROM login_attempts WHERE attempt_key = ?")
    .bind(await sha256(`${request.headers.get("CF-Connecting-IP") || "unknown"}\0${username}`)).run();
  const token = await newSession(env, user.id, body.machineId);
  if (!token) return apiFail("Impossible d'ouvrir une session.", 403);
  await env.DB.prepare("UPDATE licenses SET version = ? WHERE license_key = ?")
    .bind(body.version, licenseKey).run();
  return apiOk({
    token, username: user.username, displayName: user.display_name,
    fileSalt: user.file_salt, licenseKey, machineId: body.machineId, deviceName
  });
}

function adminApiAuthorized(request, env) {
  return adminAuthorized(request, env);
}

function requireAdmin(request, env) {
  return adminApiAuthorized(request, env) ? null : apiFail("Accès administrateur refusé.", 401);
}

async function adminLicenseList(request, env) {
  const denied = requireAdmin(request, env);
  if (denied) return denied;
  const result = await env.DB.prepare(
    "SELECT id, license_key AS licenseKey, owner, status, machine_id AS machineId, version, created_at AS createdAt, activated_at AS activatedAt FROM licenses ORDER BY id DESC LIMIT 1000"
  ).all();
  return apiOk({items: result.results});
}

async function adminCreateLicense(request, env) {
  const denied = requireAdmin(request, env);
  if (denied) return denied;
  const body = await readJson(request);
  const owner = typeof body.owner === "string" ? body.owner.trim() : "";
  if (!owner || owner.length > 120 || /[\u0000-\u001f]/.test(owner)) {
    return apiFail("Nom de propriétaire invalide.");
  }
  const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  const characters = [];
  while (characters.length < 12) {
    for (const byte of randomBytes(16)) {
      if (byte < 224) characters.push(alphabet[byte % alphabet.length]);
      if (characters.length === 12) break;
    }
  }
  const digits = characters.join("");
  const licenseKey = `LNI-${digits.slice(0, 4)}-${digits.slice(4, 8)}-${digits.slice(8, 12)}`;
  const createdAt = new Date().toISOString();
  await env.DB.prepare(
    "INSERT INTO licenses (license_key, owner, status, created_at) VALUES (?, ?, 'active', ?)"
  ).bind(licenseKey, owner, createdAt).run();
  return apiOk({licenseKey, owner, status: "active", createdAt});
}

async function adminUpdateLicense(request, env) {
  const denied = requireAdmin(request, env);
  if (denied) return denied;
  const body = await readJson(request);
  const id = Number(body.id);
  const owner = typeof body.owner === "string" ? body.owner.trim() : "";
  if (!Number.isSafeInteger(id) || id < 1 || !owner || owner.length > 120
    || /[\u0000-\u001f]/.test(owner)) return apiFail("Licence ou propriétaire invalide.");
  const result = await env.DB.prepare("UPDATE licenses SET owner = ? WHERE id = ?")
    .bind(owner, id).run();
  return result.meta?.changes ? apiOk({id, owner}) : apiFail("Licence introuvable.", 404);
}

async function adminSetLicenseStatus(request, env) {
  const denied = requireAdmin(request, env);
  if (denied) return denied;
  const body = await readJson(request);
  const id = Number(body.id);
  if (!Number.isSafeInteger(id) || id < 1 || !["active", "disabled"].includes(body.status)) {
    return apiFail("Licence ou statut invalide.");
  }
  const result = await env.DB.prepare("UPDATE licenses SET status = ? WHERE id = ?")
    .bind(body.status, id).run();
  return result.meta?.changes ? apiOk({id, status: body.status}) : apiFail("Licence introuvable.", 404);
}

async function adminDeleteLicense(request, env) {
  const denied = requireAdmin(request, env);
  if (denied) return denied;
  const body = await readJson(request);
  const id = Number(body.id);
  if (!Number.isSafeInteger(id) || id < 1) return apiFail("Identifiant de licence invalide.");
  const license = await env.DB.prepare("SELECT license_key FROM licenses WHERE id = ?").bind(id).first();
  if (!license) return apiFail("Licence introuvable.", 404);
  await env.DB.prepare("DELETE FROM licenses WHERE id = ?").bind(id).run();
  return apiOk({id, deleted: true});
}

async function adminUserList(request, env) {
  const denied = requireAdmin(request, env);
  if (denied) return denied;
  const result = await env.DB.prepare(
    "SELECT users.id, users.username, users.display_name AS displayName, users.license_key AS licenseKey, users.created_at AS createdAt, MAX(sessions.created_at) AS lastLogin FROM users LEFT JOIN sessions ON sessions.user_id = users.id GROUP BY users.id ORDER BY users.created_at DESC LIMIT 1000"
  ).all();
  return apiOk({items: result.results});
}

async function adminDeleteUser(request, env) {
  const denied = requireAdmin(request, env);
  if (denied) return denied;
  const body = await readJson(request);
  if (typeof body.id !== "string" || body.id.length > 64) return apiFail("Identifiant utilisateur invalide.");
  const result = await env.DB.prepare("DELETE FROM users WHERE id = ?").bind(body.id).run();
  return result.meta?.changes ? apiOk({id: body.id, deleted: true}) : apiFail("Utilisateur introuvable.", 404);
}

async function adminResetUser(request, env) {
  const denied = requireAdmin(request, env);
  if (denied) return denied;
  const body = await readJson(request);
  const id = body.id;
  const password = body.password;
  if (typeof id !== "string" || id.length > 64 || typeof password !== "string"
    || password.length < 12 || password.length > 256) {
    return apiFail("Identifiant invalide; le nouveau mot de passe doit contenir au moins 12 caractères.");
  }
  const salt = base64(randomBytes(16));
  const verifier = await passwordHash(password, salt);
  const results = await env.DB.batch([
    env.DB.prepare("UPDATE users SET password_salt = ?, password_hash = ? WHERE id = ?")
      .bind(salt, verifier, id),
    env.DB.prepare("DELETE FROM sessions WHERE user_id = ?").bind(id)
  ]);
  return results[0].meta?.changes ? apiOk({id, sessionsRevoked: true}) : apiFail("Utilisateur introuvable.", 404);
}

async function adminSummary(request, env) {
  const denied = requireAdmin(request, env);
  if (denied) return denied;
  const [licenseCounts, userCounts, logins, versions] = await Promise.all([
    env.DB.prepare(
      "SELECT COUNT(*) AS total, SUM(CASE WHEN status = 'active' THEN 1 ELSE 0 END) AS active, SUM(CASE WHEN activated_at IS NOT NULL THEN 1 ELSE 0 END) AS activations FROM licenses"
    ).first(),
    env.DB.prepare("SELECT COUNT(*) AS total FROM users").first(),
    env.DB.prepare("SELECT COUNT(*) AS total FROM sessions WHERE created_at >= ?")
      .bind(Date.now() - 24 * 60 * 60 * 1000).first(),
    env.DB.prepare(
      "SELECT version, COUNT(*) AS count FROM licenses WHERE activated_at IS NOT NULL GROUP BY version ORDER BY count DESC"
    ).all()
  ]);
  return apiOk({licenses: licenseCounts, users: userCounts, loginsLast24Hours: logins.total, versions: versions.results});
}

async function listApps(request, env) {
  const body = await readJson(request);
  const search = typeof body.search === "string" ? body.search.trim().slice(0, 80) : "";
  const pattern = `%${search}%`;
  const result = await env.DB.prepare(
    "SELECT id, name, description, version, category, min_os_version AS minOsVersion, download_url AS downloadUrl, sha256 FROM apps WHERE enabled = 1 AND (id LIKE ? OR name LIKE ? OR description LIKE ?) ORDER BY name LIMIT 100"
  ).bind(pattern, pattern, pattern).all();
  const items = result.results.filter(item => {
    try {
      return new URL(item.downloadUrl).protocol === "https:" && /^[a-f0-9]{64}$/i.test(item.sha256);
    } catch {
      return false;
    }
  });
  return apiOk({items});
}

async function checkUpdate(request, env) {
  const body = await readJson(request);
  if (!validOsVersion(body.currentVersion)) return apiFail("Version actuelle invalide.");
  const current = await currentManifest(env);
  if (!current) return apiOk({available: false});
  return apiOk({
    available: current.manifest.version !== body.currentVersion,
    version: current.manifest.version,
    manifest: current.manifest,
    signature: current.signature
  });
}

export default {
  async fetch(request, env) {
    if (request.method === "OPTIONS") return jsonResponse({});
    const url = new URL(request.url);
    try {
      if (request.method === "POST" && url.pathname === "/api/license/verify") return verifyLicense(request, env, false);
      if (request.method === "POST" && url.pathname === "/api/license/activate") return verifyLicense(request, env, true);
      if (request.method === "POST" && url.pathname === "/api/user/register") return registerLicensedUser(request, env);
      if (request.method === "POST" && url.pathname === "/api/user/login") return loginLicensedUser(request, env);
      if (request.method === "POST" && url.pathname === "/api/apps/list") return listApps(request, env);
      if (request.method === "POST" && url.pathname === "/api/update/check") return checkUpdate(request, env);
      if (request.method === "POST" && url.pathname === "/api/admin/summary") return adminSummary(request, env);
      if (request.method === "POST" && url.pathname === "/api/admin/licenses/list") return adminLicenseList(request, env);
      if (request.method === "POST" && url.pathname === "/api/admin/licenses/create") return adminCreateLicense(request, env);
      if (request.method === "POST" && url.pathname === "/api/admin/licenses/update") return adminUpdateLicense(request, env);
      if (request.method === "POST" && url.pathname === "/api/admin/licenses/status") return adminSetLicenseStatus(request, env);
      if (request.method === "POST" && url.pathname === "/api/admin/licenses/delete") return adminDeleteLicense(request, env);
      if (request.method === "POST" && url.pathname === "/api/admin/users/list") return adminUserList(request, env);
      if (request.method === "POST" && url.pathname === "/api/admin/users/delete") return adminDeleteUser(request, env);
      if (request.method === "POST" && url.pathname === "/api/admin/users/reset") return adminResetUser(request, env);
      if (request.method === "POST" && url.pathname === "/v1/admin/invites") return createInvite(request, env);
      if (request.method === "POST" && url.pathname === "/v1/admin/releases/publish") return publishRelease(request, env);
      if (request.method === "POST" && url.pathname === "/v1/account/register") return register(request, env);
      if (request.method === "POST" && url.pathname === "/v1/account/login") return login(request, env);
      if (request.method === "POST" && url.pathname === "/v1/devices/list") {
        const user = await authenticatedUser(request, env);
        return user ? listDevices(user, env) : fail("Session invalide.");
      }
      if (request.method === "POST" && url.pathname === "/v1/devices/revoke") {
        const user = await authenticatedUser(request, env);
        return user ? updateDevice(request, user, env, false) : fail("Session invalide.");
      }
      if (request.method === "POST" && url.pathname === "/v1/devices/restore") {
        const user = await authenticatedUser(request, env);
        return user ? updateDevice(request, user, env, true) : fail("Session invalide.");
      }
      if (request.method === "POST" && url.pathname === "/v1/files/list") {
        const user = await authenticatedUser(request, env);
        return user ? listFiles(user, env) : fail("Session invalide.");
      }
      if (request.method === "POST" && url.pathname === "/v1/files/get") {
        const user = await authenticatedUser(request, env);
        return user ? getFile(request, user, env) : fail("Session invalide.");
      }
      if (request.method === "POST" && url.pathname === "/v1/files/put") {
        const user = await authenticatedUser(request, env);
        return user ? putFile(request, user, env) : fail("Session invalide.");
      }
      if (request.method === "GET" && url.pathname === "/v1/integrity/key") {
        return env.RELEASE_PUBLIC_KEY ? ok({publicKey: env.RELEASE_PUBLIC_KEY}) : fail("Clé de publication non configurée.");
      }
      if (request.method === "GET" && url.pathname === "/v1/integrity/manifest") {
        const current = await currentManifest(env);
        return current ? ok(current) : fail("Aucune version signée publiée.");
      }
      if (request.method === "GET" && url.pathname === "/v1/integrity/file") {
        return releaseFile(request, env);
      }
      return fail("Route introuvable.");
    } catch (error) {
      console.error("Worker request failed:", error);
      const invalidRequest = error instanceof SyntaxError
        || error.message === "Requête trop volumineuse."
        || error.message === "Objet JSON attendu.";
      const message = invalidRequest ? "Requête invalide." : "Erreur interne du service.";
      if (url.pathname.startsWith("/api/")) return apiFail(message, invalidRequest ? 400 : 500);
      return jsonResponse({ok: false, error: message}, invalidRequest ? 400 : 500);
    }
  }
};
