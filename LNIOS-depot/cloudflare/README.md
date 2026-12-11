# LNI OS Cloudflare deployment

The Worker and Pages files are deployment-ready source, not a deployed service.
This setup uses Workers, Pages and D1 only; it does not require an R2 bucket.
the Worker URL, D1, the signing keys, and `ADMIN_TOKEN` must be configured in
the owning Cloudflare account before activation or administration can work.
Do not commit any token or private key.

## D1 database

In the Cloudflare dashboard, create a D1 database named `lnios-accounts`.
For a new database, open its SQL Console and execute `schema.sql`, followed in
order by `migrations/0002_devices.sql`, `0003_licenses_apps.sql`,
`0004_builtin_apps.sql`, and `0005_d1_file_storage.sql`.

For an existing database, do not run `schema.sql` again. Apply only migrations
that have not already been applied. Migration 0005 stores encrypted account
files and signed release artifacts in D1, so no R2 binding or bucket is needed.
Existing files that were stored in R2 are not copied automatically; their
owners must re-upload them before the old R2 bucket can be removed.

D1's Workers Free plan has daily read/write and total storage quotas. Monitor
usage in Cloudflare; requests can fail when free quotas are exhausted.

## Worker

In **Workers & Pages**, create a Worker named `lnios-api`, open its online code
editor, and replace the example with `src/index.js`. Add this D1 binding in the
Worker settings:

| Binding name | Resource |
|---|---|
| `DB` | D1 database `lnios-accounts` |

Add `ADMIN_TOKEN` as a Worker secret. The Worker fails closed for admin routes
when this secret is absent. Do not put this token in the client or repository.

The client and Pages dashboard default to
`https://lnios-api.contact-lenoobinconnu.workers.dev`. A custom domain is
optional; if you use another HTTPS Worker URL, update `System/cloud-config.lua`
and the Pages sign-in URL. DNS, TLS and ownership of custom domains are external
Cloudflare configuration and are not verified here.

## Admin Pages

Create a Cloudflare Pages project using direct upload and upload
`pages/admin/index.html`. In the dashboard sign-in form, enter the HTTPS Worker
URL and `ADMIN_TOKEN`. The token stays in page memory only and is discarded on
sign-out or reload.

The dashboard supports license creation/edit/deactivation/reactivation/deletion,
user listing/deletion/password reset, and activation/login/version monitoring.
License keys are visible to administrators in the license list.

## API contract

All new API routes use POST and return `{ "success": true, "data": ... }` or
`{ "success": false, "error": "..." }`. Public routes:

| Route | Purpose |
|---|---|
| `/api/license/verify` | Verify an active license bound to a machine |
| `/api/license/activate` | Bind an active, unbound license to a machine |
| `/api/user/register` | Register a PBKDF2-SHA-256 account against an activated license |
| `/api/user/login` | Verify password, license status and machine binding |
| `/api/apps/list` | Search the enabled, hash-pinned D1 app catalog |
| `/api/update/check` | Check the current signed release manifest |

`/api/admin/*` uses `Authorization: Bearer <ADMIN_TOKEN>`. The pre-existing
`/v1/account/*`, `/v1/devices/*` and `/v1/files/*` routes remain for existing
accounts and encrypted file sync.

Signed release publishing is optional. It requires `RELEASE_PRIVATE_KEY` as a
Worker secret and `RELEASE_PUBLIC_KEY` as a Worker variable/secret. Release
artifacts are stored in D1. The installer currently downloads repository
source directly, and the client updater does not yet verify release signatures.

## Operational limits

- No credentials, account identifiers or deployed Worker/D1 state are provided
  in this repository. A successful source change does not mean the API is live.
- The client requires Internet access and a Data Card for activation, login and
  application hash verification. There is no offline license acceptance.
- A local administrator can modify Lua code or its interpreter. Server-side
  license/account decisions prevent a locally fabricated license from being
  accepted by the service, but do not make a client-owned computer tamper-proof.
- Minecraft 1.21.11 / OpenComputers Reboot compatibility needs testing in the
  actual modpack and hardware environment.
