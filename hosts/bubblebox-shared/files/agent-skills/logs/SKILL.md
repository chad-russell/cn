---
name: logs
description: Query the homelab's central log store (OpenObserve on bees) — SQL search across every host's journald, field reference, auth, and when to prefer journalctl. Use when hunting errors across hosts or services, investigating anything older than a day or two, doing post-mortems on a dead host, or asking "what went wrong / what changed" fleet-wide.
---

# Central logs (OpenObserve)

Evaluated and deployed 2026-09-25 (OpenObserve chosen over rootprint —
one service instead of three; agent-first usage made UI polish irrelevant).

Topology:

- **OpenObserve** — podman quadlet on bees, `10.10.0.6:5080` (Nebula only),
  UI/API at https://logs.internal.crussell.io (`hosts/bees/openobserve.nix`).
  Single-node mode; memory capped (`ZO_MEMORY_CACHE_MAX_SIZE=1024` MB).
- **Parquet data** — shared RustFS on nas `10.10.0.3:9000`, bucket
  `openobserve` (`hosts/nas/rustfs.nix`), 365-day retention.
- **Shippers** — Vector on bee/bees/nas/gateway
  (`modules/vector-log-shipper.nix`) ships the full journald as JSON over
  HTTP to OpenObserve's ingest endpoint (`/api/default/default/_json`,
  basic auth), including all podman container output (podman logs to
  journald). 256 MiB disk buffer per host, so brief OpenObserve downtime
  loses nothing.

## The tool — use this first

`scripts/logs-query.sh` (this skill's dir) wraps auth, the epoch-microsecond
time window, JSON escaping, and result formatting. Run it from any NixOS
host (creds come from the local agenix file via sudo, falling back to bees
over SSH):

```bash
<path-to-this-skill>/scripts/logs-query.sh \
  "SELECT host, unit, level, message FROM \"default\" WHERE level = 'ERROR' ORDER BY _timestamp DESC" 60
```

Args: SQL (required — stream is `"default"`), optional minutes window
(default 30; ALWAYS bounded), `--raw` for the full JSON response. Default
output is one line per hit: `host unit [LEVEL] message` (with `cnt=` when
the line came from a named container); hit count goes to stderr.

Only hand-roll curl (below) when the script is unavailable.

## When to use this vs journalctl

Use OpenObserve for: anything older than ~1–2 days (host journals rotate
at ~4 GB and old history ONLY exists here), anything spanning multiple
hosts, "summarize/count errors" questions, and post-mortems of hosts that
are down (their journal is unreachable; this store is not).

Still use `journalctl` (over SSH) for: live tailing on a host that's up
(`journalctl -u X -f`), sub-minute-fresh events (ingest lags seconds to
~a minute), and anything on a host that can't reach bees.

## Auth (do not print the password)

Creds live in agenix `openobserve-env.age` (`ZO_ROOT_USER_EMAIL` /
`ZO_ROOT_USER_PASSWORD`). On bees they decrypt to
`/run/agenix/openobserve-env` (root-readable).

```bash
# From bee: fetch creds into shell vars without echoing them
readarray -t creds < <(ssh -o IdentitiesOnly=yes crussell@10.10.0.6 \
  '/run/wrappers/bin/sudo grep -E "^ZO_ROOT_USER" /run/agenix/openobserve-env' \
  | cut -d= -f2-)
OO_USER="${creds[0]}"; OO_PASS="${creds[1]}"
curl -s -u "$OO_USER:$OO_PASS" https://logs.internal.crussell.io/api/default/streams
```

Chad's UI login is the same email/password (decrypt the agenix file).

## Querying

Org `default`, stream `default`. Search API (epoch times are in
**microseconds**):

```bash
now_us=$(( $(date +%s) * 1000000 )); ago_us=$(( now_us - 3600 * 1000000 ))
curl -s -u "$OO_USER:$OO_PASS" \
  https://logs.internal.crussell.io/api/default/_search \
  -H 'Content-Type: application/json' \
  -d "{\"query\":{\"sql\":\"SELECT _timestamp, host, unit, level, message FROM \\\"default\\\" WHERE level = 'ERROR' ORDER BY _timestamp DESC LIMIT 100\",\"start_time\":$ago_us,\"end_time\":$now_us,\"from\":0,\"size\":100}}" | jq .
```

Fields (Vector remap drops raw journald metadata; this is the queryable set):

| field      | meaning                                                  |
| ---------- | -------------------------------------------------------- |
| `_timestamp` / `timestamp` | event time (µs epoch)                     |
| `host`     | hostname the journal came from (bees/bee/nas/gateway)    |
| `unit`     | systemd unit minus `.service`; kernel logs say `kernel`  |
| `container`| podman `CONTAINER_NAME` when the line came from a quadlet |
| `level`    | ERROR / WARNING / INFO / DEBUG (from journald PRIORITY)  |
| `message`  | the log line                                             |

Recipes (swap the WHERE clause; always bound `start_time`/`end_time`):

- Full-text grep across everything: `WHERE match_all('connection refused')`
- One host: `AND host = 'bees'`; one unit: `AND unit = 'caddy'`
- What blew up: `SELECT unit, count(*) AS n FROM "default" WHERE level = 'ERROR' GROUP BY unit ORDER BY n DESC`
- Over time: `SELECT histogram(_timestamp, '5 minutes') AS t, count(*) AS n FROM "default" WHERE ... GROUP BY t ORDER BY t`
- Around a time: `WHERE _timestamp > <µs> AND _timestamp < <µs>`

## Ops quick reference

```bash
# bees: hub + its own shipper
ssh crussell@10.10.0.6 '/run/wrappers/bin/sudo systemctl status openobserve vector'
# nas: storage + bucket init + shipper
ssh crussell@10.10.0.3 '/run/wrappers/bin/sudo systemctl status rustfs rustfs-bucket-init vector'
# freshness checks already alert via ntfy: bees-logs (hub /health), nas-rustfs (/health/ready)
```

Upgrading OpenObserve = edit the digest pin in
`hosts/bees/openobserve/openobserve.container`, deploy bees, `systemctl restart
openobserve.service` (image pull happens at start). RustFS likewise
(`hosts/nas/rustfs.container`). Rotate S3/root creds by re-encrypting
BOTH `openobserve-env.age` and `rustfs-env.age` (values are duplicated —
see secrets/secrets.nix) and redeploying all hosts.
