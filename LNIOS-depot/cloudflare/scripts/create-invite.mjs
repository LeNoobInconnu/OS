const apiUrl = process.env.LNIOS_API_URL?.replace(/\/+$/, "");
const adminToken = process.env.LNIOS_ADMIN_TOKEN;
if (!apiUrl?.startsWith("https://") || !adminToken) {
  throw new Error("Configure LNIOS_API_URL et LNIOS_ADMIN_TOKEN avant de continuer.");
}

const response = await fetch(`${apiUrl}/v1/admin/invites`, {
  method: "POST",
  headers: {Authorization: `Bearer ${adminToken}`}
});
const result = await response.json();
if (!result.ok) throw new Error(result.error || `Création refusée (${response.status}).`);
console.log("Code d'invitation (utilisable une seule fois, valable 24 h) :");
console.log(result.data.code);
