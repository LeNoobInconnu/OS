import {webcrypto} from "node:crypto";

const pair = await webcrypto.subtle.generateKey(
  {name: "ECDSA", namedCurve: "P-256"},
  true,
  ["sign", "verify"]
);
const privateDer = new Uint8Array(await webcrypto.subtle.exportKey("pkcs8", pair.privateKey));
const publicDer = new Uint8Array(await webcrypto.subtle.exportKey("spki", pair.publicKey));
const encode = bytes => Buffer.from(bytes).toString("base64");

console.log("Conserve la clé privée uniquement comme secret Cloudflare.");
console.log("Clé privée PKCS#8 (à saisir avec wrangler secret put RELEASE_PRIVATE_KEY) :");
console.log(encode(privateDer));
console.log("");
console.log("Clé publique SPKI (publique, à mettre dans wrangler.toml et cloud-config.lua) :");
console.log(encode(publicDer));
