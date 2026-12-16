---
name: prototype-app
description: Build, deploy, iterate, and tear down lightweight personal apps, stateful dashboards, interactive visuals, and micro-agents on Cloudflare Workers + SQLite Durable Objects via the chad/lab monorepo (crussell.dev). Use whenever Chad asks to prototype an app, build a quick web tool/tracker/dashboard, create a stateful artifact, or tear down a lab app.
---

# Prototype App (Cloudflare Workers + Durable Objects)

Rapid-prototyping workflow for personal apps and experiments using the `chad/lab` monorepo and stock `wrangler`. No manual Forgejo repo setup and no `cn` NixOS PRs.

## 1. Pick the Right Tier First

Before building, confirm this belongs in `chad/lab`:

| Tier | Where | Use When |
| --- | --- | --- |
| **Tier 0** | `artifacts.internal.crussell.io` — run `publish-artifact <file-or-dir> [slug] --title … --lane glen\|gloo` (on PATH on bee, bees, think; prints the URL) | One-shot static HTML/SVG visual with zero backend/state |
| **Tier 1 (this skill)** | **`chad/lab` → Cloudflare Workers + SQLite DO (`crussell.dev`)** | Stateful personal apps, trackers, interactive dashboards, scheduled micro-agents (Alarms/Cron), WebSocket tools, shareable family utilities |
| **Tier 2** | `preview` CLI (`pv-*.preview.internal.crussell.io`) | Work previews or short-lived prototypes needing Python, native Linux binaries, GPU, or private Nebula backends |
| **Tier 3** | `cn` NixOS + Podman quadlets (PR-reviewed) | Long-lived appliances (Jellyfin, Immich, *arr), GPU services, or apps holding high-stakes local-only secrets (e.g. live brokerage trading keys) or calling private Nebula IPs (`10.10.0.x`) |

**Never deploy to Cloudflare** if the app needs direct Nebula access (`llama-server`, `comfyui`, `homeassistant`, `nas`) or holds high-stakes local-only secrets.

## 2. Access Tiers (Fail-Closed Default)

Cloudflare Access is configured once for `*.crussell.dev` (Chad-only), giving instant free TLS via Universal SSL. **Fail closed by default** — never open a `*.crussell.dev` app to the public unless Chad explicitly asks for public access:

- **Default (`auth`):** `<slug>.crussell.dev` (`"workers_dev": false`) — protected at Cloudflare's edge before the Worker runs. Always use this unless Chad explicitly asks for public access.
- **Public (`pub`) on `<slug>.crussell.dev`:** when Chad explicitly asks for a public `<slug>.crussell.dev` URL, `CLOUDFLARE_API_TOKEN` includes zone-level `Access: Apps and Policies (Edit)` on `crussell.dev`, so agents can directly create a zone-level Self-Hosted Access application + `Bypass: Everyone` policy via `POST https://api.cloudflare.com/client/v4/zones/<crussell.dev-zone-id>/access/apps` (no manual dashboard step needed; look up the `crussell.dev` zone ID via `GET /client/v4/zones?name=crussell.dev`). Alternatively, for throwaway public demos that don't need a custom domain, set `"workers_dev": true` and omit `routes` to publish on `https://lab-<slug>.<account>.workers.dev`.

Never build username/password login screens inside lab apps. If a `*.crussell.dev` app wants the signed-in user's email, read the `Cf-Access-Authenticated-User-Email` request header.

## 3. Repository & Identity

- **Repo:** `git.crussell.io/chad/lab` (local checkout: `~/Code/lab`, or clone if absent).
- **`glen` has direct push access to `main`**—no PR required for lab prototypes.
- **Commits:** author as `Glen <glen@noreply.git.crussell.io>`.
- **Pushes:** use `FORGEJO_TOKEN` over HTTPS (`https://glen:${FORGEJO_TOKEN}@git.crussell.io/chad/lab.git`) or `glen`'s SSH key; never push as `chad` and never commit tokens into `.git/config`.
- **Worker naming:** always prefix the Worker `name` in `wrangler.jsonc` with `lab-<slug>` (e.g. `lab-meal-tracker`).

## 4. Golden Stack (`templates/do-app`)

Always start by copying `templates/do-app/` into `apps/<slug>/` rather than inventing a new stack:

- **Backend + State:** Cloudflare Workers + **Hono** + **SQLite Durable Object** (`new_sqlite_classes` migration in `wrangler.jsonc`). Use the DO's embedded SQLite (`ctx.storage.sql`) for persistence, `alarm()` for scheduled tasks, and Hibernatable WebSockets for live updates.
- **Frontend:** **Vite + React + Tailwind CSS**, built to `dist/` and served by **Workers Static Assets** (`assets.directory = "./dist"` with `not_found_handling = "single-page-application"`) so backend + UI ship as one deploy unit.
- **Design defaults:** clean, dark-friendly, mobile-first layout matching the template's styling unless Chad asks for a different aesthetic.

## 5. Create & Deploy Workflow

1. **Sync `chad/lab`:**
   ```bash
   mkdir -p ~/Code && cd ~/Code
   [ -d lab/.git ] || git clone "https://glen:${FORGEJO_TOKEN}@git.crussell.io/chad/lab.git" lab
   cd ~/Code/lab && git pull --ff-only
   ```
2. **Scaffold from template:**
   ```bash
   cp -r templates/do-app apps/<slug>
   cd apps/<slug>
   ```
3. **Configure `wrangler.jsonc`:**
   - Set `"name": "lab-<slug>"`
   - Default fail-closed route (behind `*.crussell.dev` Cloudflare Access):
     ```jsonc
     "workers_dev": false,
     "routes": [
       { "pattern": "<slug>.crussell.dev", "custom_domain": true }
     ]
     ```
     *(If Chad explicitly asked for a public/shareable URL, omit `routes` and set `"workers_dev": true`.)*
   - Keep `"durable_objects"` and `"migrations"` (`"new_sqlite_classes"`) intact if using state.
4. **Install, implement, and verify locally:**
   ```bash
   npm install
   npm run check
   npm run build
   ```
   Test API routes locally with `wrangler dev` when non-trivial.
5. **Deploy with stock `wrangler`:**
   `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` are provided automatically by Nix/agenix (`secrets/cloudflare-lab-token.age`).
   ```bash
   wrangler deploy
   ```
6. **Verify live URL:**
   - For `<slug>.crussell.dev` (`auth`): confirm unauthenticated `curl -sI https://<slug>.crussell.dev` returns a `302` redirect to Cloudflare Access (proving the edge gate is active).
   - For `pub` (`<slug>.crussell.dev` with Access Bypass or `*.workers.dev`): confirm `curl -sf https://<url>/api/health` returns `200`.
7. **Update `APPS.md` and push to `main`:**
   - Add/update the row in `~/Code/lab/APPS.md` (`slug`, `title`, `tier`, `url`, `created`, `description`).
   - Commit as `Glen <glen@noreply.git.crussell.io>` and push to `main`.
8. **Report back concisely:** live URL, access tier (`auth` or `pub`), what was built, and the one-liner to tear it down.

## 6. Teardown Workflow

When Chad asks to remove a prototype:

```bash
cd ~/Code/lab/apps/<slug>
wrangler delete --force
cd ~/Code/lab
rm -rf apps/<slug>
# Remove the row from APPS.md, commit as Glen, and push to main
```

Deleting the Worker via `wrangler delete` automatically removes its Custom Domain and Durable Object storage; if a zone-level Access Bypass app was created for `<slug>.crussell.dev`, delete it via `DELETE /client/v4/zones/<zone-id>/access/apps/<app-id>` as well. Git history in `chad/lab` preserves the source code if ever needed later.
