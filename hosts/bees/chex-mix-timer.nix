# ── Chex Mix Timer: holiday party timer (chex-mix-timer.crussell.io) ──
#
# React + Vite PWA: a 15-minute × 4-round oven timer for the Chex Mix
# recipe. Each round's alert is delivered two ways — in-page alarm (song
# + vibration) while the app is open, and a Web Push notification when
# it is not — so people can lock their phones between rounds.
#
# History: ran as hand-run docker compose on k4 (192.168.20.64:8732),
# tracked here only by its Caddy route + uptime monitor. Retired
# 2026-05-04 when k4 was wiped ("until next holiday season"); the route
# comment was dropped 2026-06-14. Brought back 2026-12 as declarative
# quadlets. App repo: github.com/chad-russell/chex-mix-timer.
#
# Stack on bees (all rootful system quadlets):
#
#   chex-mix-timer.network    — bridge; DNS aliases are the service
#                               roles (backend, redis) so the image's
#                               own nginx.conf works unmodified
#   chex-mix-timer-redis      — Redis 7, AOF, named volume
#                               chex_mix_redis_data; Notify=healthy
#   chex-mix-timer-backend    — Express + BullMQ + web-push :8080
#                               (no published port); VAPID keys from
#                               /run/agenix/chex-mix-timer-env
#   chex-mix-timer-frontend   — static build + nginx, :8732 → gateway
#                               Caddy (hosts/gateway/caddy.nix)
#
# Images come from the app repo's GitHub Actions (merge to main →
# ghcr.io/chad-russell/chex-mix-timer-{frontend,backend}:latest; public
# packages, pulled anonymously). Backend + frontend carry
# AutoUpdate=registry and are rolled forward by the nightly
# podman-auto-update; Redis is version-pinned on purpose.
#
# Push model: the server keeps NO subscription registry. Each client
# POSTs its own subscription + the round's end time; BullMQ holds one
# delayed job per endpoint that fires the signed push. The queue lives
# in Redis, so a backend restart mid-round does not lose a pending
# alert. That data is ephemeral by nature — the named volume is in
# restic scope only because it lives under /var/lib/containers.
#
# VAPID keys: the pair signs every push and is the app's identity to the
# push services. Every subscription issued under a previous pair is
# invalid after a rotation — the client detects the change on next visit
# and resubscribes (src/lib/push.ts), so installed home-screen apps
# self-heal once opened.
#
# Rotating (learned the hard way 2026-12-03, see secrets.nix): generate
# with the app's `node scripts/vapid-keys.mjs <envfile>`, which PROVES the
# pair (scalar derives to the point, and a web-push VAPID signature
# verifies under the public key) before writing. Encrypt with
# `age -r <crussell key>`, then `age -d … | tee /tmp/e` and
# `node scripts/vapid-keys.mjs --verify /tmp/e` on the decrypted file.
# Never slice a private scalar off the tail of a DER export. Then deploy:
# chex-mix-timer-secret-sync.service restarts the backend on that switch.
#
# Verify: https://chex-mix-timer.crussell.io → timer; then on bees
#   systemctl status chex-mix-timer-{redis,backend,frontend}
#   curl -s http://127.0.0.1:8732/api/vapidPublicKey     # all images
#   curl -s http://127.0.0.1:8732/api/health             # images ≥ v0.0.11

{ pkgs, ... }:

{
  age.secrets.chex-mix-timer-env = {
    file = ../../secrets/chex-mix-timer-env.age;
    mode = "0600";
  };

  environment.etc."containers/systemd/chex-mix-timer.network" = {
    source = ./chex-mix-timer/chex-mix-timer.network;
    mode = "0644";
  };
  environment.etc."containers/systemd/chex-mix-timer-redis.container" = {
    source = ./chex-mix-timer/chex-mix-timer-redis.container;
    mode = "0644";
  };
  environment.etc."containers/systemd/chex-mix-timer-backend.container" = {
    source = ./chex-mix-timer/chex-mix-timer-backend.container;
    mode = "0644";
  };
  environment.etc."containers/systemd/chex-mix-timer-frontend.container" = {
    source = ./chex-mix-timer/chex-mix-timer-frontend.container;
    mode = "0644";
  };

  # Deploys do not restart quadlet-generated units on their own — not for a
  # changed .container file, and not for a drop-in either (verified live
  # 2026-12-03: #168 shipped a drop-in carrying the secret's hash and the
  # switch restarted nothing). A rewritten EnvironmentFile certainly does
  # not. So after a key rotation the container would keep signing with the
  # OLD pair until some unrelated restart (image auto-update, reboot) — and
  # at that moment every subscription made against the old pair would stop
  # working at once.
  #
  # This unit closes that gap by asking the only question that matters:
  # is the running container on the secret that is on disk? It runs on every
  # switch and boot; the comparison is content-based, so there is no state
  # to drift and no restart when nothing changed. (The frontend follows via
  # its Requires= on the backend.)
  systemd.services.chex-mix-timer-secret-sync = {
    description = "Restart chex-mix-timer-backend unless it runs on the current VAPID secret";
    after = [ "chex-mix-timer-backend.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig.Type = "oneshot";
    script = ''
      # `cmd | grep | sort || true`: the pipeline binds tighter than `||`.
      # An empty "running" simply means the container is not there.
      running="$(${pkgs.podman}/bin/podman inspect --format '{{range .Config.Env}}{{println .}}{{end}}' chex-mix-timer-backend 2>/dev/null | grep '^VAPID_' | sort || true)"
      wanted="$(grep '^VAPID_' /run/agenix/chex-mix-timer-env | sort || true)"
      if [ -n "$wanted" ] && [ "$running" != "$wanted" ]; then
        echo "backend is not on the current VAPID secret; restarting it"
        # A restart that fails is the backend's own OnFailure's job to report.
        systemctl restart chex-mix-timer-backend.service || true
      fi
    '';
  };

  # Output-layer monitoring, hourly: a dead timer backend is silent —
  # the page still loads and the in-page alarm still works; only the
  # push alerts quietly stop. /api/health (image ≥ v0.0.11) reports the
  # Redis + VAPID state behind it. Images older than that have no such
  # route, so a 404 falls back to the key endpoint.
  homelab.freshnessChecks.chex-mix-timer = {
    description = "Chex Mix Timer";
    onCalendar = "hourly";
    checkCommand = ''
      base=http://127.0.0.1:8732
      curl="${pkgs.curl}/bin/curl"
      jq="${pkgs.jq}/bin/jq"
      if body="$($curl -fsS --max-time 10 "$base/api/health" 2>&1)"; then
        if $jq -e '.ok == true' <<<"$body" >/dev/null; then
          echo "ok: $body"
        else
          echo "degraded: $body"
          exit 1
        fi
      else
        code="$($curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$base/api/health" || echo 000)"
        if [ "$code" != 404 ]; then
          echo "/api/health unreachable (HTTP $code)"
          exit 1
        fi
        # Legacy image (pre-/api/health): at least prove the API answers.
        if $curl -fsS --max-time 10 "$base/api/vapidPublicKey" \
             | $jq -e '.publicKey | type == "string" and length > 0' >/dev/null; then
          echo "ok (legacy image, no /api/health)"
        else
          echo "frontend up but the API key endpoint failed"
          exit 1
        fi
      fi
    '';
  };
}
