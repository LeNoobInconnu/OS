import {readFile} from "node:fs/promises";
import {dirname, resolve} from "node:path";
import {fileURLToPath} from "node:url";

const depotRoot = resolve(dirname(fileURLToPath(import.meta.url)), "../..");

const apiUrl = process.env.LNIOS_API_URL?.replace(/\/+$/, "");
const adminToken = process.env.LNIOS_ADMIN_TOKEN;
const version = process.argv[2];
if (!apiUrl?.startsWith("https://") || !adminToken || !version) {
  throw new Error("Usage: LNIOS_API_URL=... LNIOS_ADMIN_TOKEN=... node cloudflare/scripts/publish-release.mjs VERSION");
}

const files = [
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
];
const artifacts = {};
for (const path of files) {
  artifacts[path] = (await readFile(resolve(depotRoot, path))).toString("base64");
}

const response = await fetch(`${apiUrl}/v1/admin/releases/publish`, {
  method: "POST",
  headers: {
    Authorization: `Bearer ${adminToken}`,
    "Content-Type": "application/json"
  },
  body: JSON.stringify({version, artifacts})
});
const result = await response.json();
if (!result.ok) throw new Error(result.error || `Publication refusée (${response.status}).`);
console.log(`Version ${version} publiée et signée (${files.length} fichiers).`);
