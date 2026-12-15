---
name: proton-pass
description: Read — and, only when Chad explicitly asks, write — secrets in the household Proton Pass "Glen" vault from bee as the audited agent identity hermes-bee, via pass-cli. Use when a task needs a credential, token, or secret that is not a boot-critical agenix secret (those live in ~/Code/cn/secrets).
---

# Proton Pass CLI (household "Glen" vault)

## Two secret lanes, never mixed

**agenix** (`~/Code/cn/secrets/*.age`) holds every boot-critical secret
— Nebula keys, restic, S3, bot tokens, harness env — and decrypts
offline at boot. **Proton Pass** is only the agent-scoped/ad-hoc lane:
the agent holds a scoped, expiring, revocable agent token (a personal
access token with audit logging), and the bootstrap PAT itself is the
agenix secret `proton-pass-env.age`. "Agenix guards the key to the
kingdom; Pass holds the kingdom" — a Proton API outage must never take
the homelab down, so boot secrets never migrate into Pass.

## Reading a secret (the 90% case)

```bash
<path-to-this-skill>/scripts/pp-read.sh 'pass://Glen/<item>/<field>' 'why'
```

The wrapper sources `/run/agenix/proton-pass-env`, sets session dir +
key provider + `PROTON_PASS_AGENT_REASON`, auto-logins if the 2h session
is gone, then `exec pass-cli item view <ref>`. It prints the secret to
stdout for ephemeral use — never paste it into chat, logs, or committed
files. `pp-relogin.sh` (same dir) refreshes a session explicitly; both
honor `PROTON_PASS_ENV_FILE` / `PROTON_PASS_SESSION_DIR`.

## Manual invocation (= what the wrapper sets up)

```bash
set -a; . /run/agenix/proton-pass-env; set +a    # PAT + ENCRYPTION_KEY
export PROTON_PASS_SESSION_DIR=/var/lib/hermes/.hermes/pass-cli-session
export PROTON_PASS_KEY_PROVIDER=env              # headless: no kernel keyring
export PROTON_PASS_AGENT_REASON='<reason, ≤300 chars>'
pass-cli item view 'pass://Glen/<item>/<field>'
```

Set it all together, or the call fails with `Command is not logout
there is no session` / `requires an authenticated client`.

## Sessions and tokens

PAT sessions live 2h; re-login refreshes while the token stays valid.
Identity `hermes-bee`; renewal is Chad's (`agent renew` shows the new
token ONCE, kills the old; agenix secret re-encrypted + bee redeployed).
Fresh login also failing = token expired — ping Chad. Key provider `env`
per-invocation; one session dir per agent (sharing clobbers).

## Secret references

`pass://<vault>/<item>/<field>` — case-sensitive, first-match-wins
(prefer IDs); sections `Item/Section.field`; TOTP resolves live;
`--output json`; `pass-cli run` injects refs as env. The subcommand is
`item view` (no read/get aliases in 2.3.3).

## Writing — restraint is policy

Grant today: **editor** on Glen (2026-09-07, up from viewer); editor is
capability, not license. Create/update ONLY when Chad explicitly asks;
never modify or trash items he created. Audited commands (`item view`,
`item create*`, `item update`, `item trash`, `item untrash`, `item
move`, `vault update`) require a non-empty `PROTON_PASS_AGENT_REASON`
≤300 chars that never leaks the secret. Item-kind subcommands each have
their own flags — run `<sub> --help` first (notes:
`item create note --vault-name Glen --title <t> --note <c>`); pass
secret VALUES programmatically, never interpolated shell literals;
shred staging files. Grants: `agent access grant <name> --vault-name X
[--item-title Y] [--role viewer|editor|manager]`, default viewer;
re-granting over an existing grant returns NotAllowed (revoke first);
never hand editor/manager to read-only automation. Audit: Chad reviews
`pass-cli agent monitor hermes-bee` — entries carry item, vault,
action, reason.

## Guardrails (hard)

1. Boot secrets never live in Pass as an operational source — agenix
   stays source of truth. Exception (D-022, 2026-09-19): a DR BACKUP
   COPY of the agenix age identity lives in Glen as "agenix age
   identity (DR backup)" — recovery copy only, byte-verified; services
   keep reading agenix.
2. Employer-lane (gloo) credentials stay OUT of the household vault.
3. Chad's private personal profile never gets Pass access.

## Gotchas

- dsh-sandbox shells: `/var/lib/hermes` is READ-ONLY → pass-cli dies
  with "Error opening temp session file (Read-only file system)".
  Workaround: `export TMPDIR=<writable>` +
  `PROTON_PASS_SESSION_DIR=<writable>/pass-session`, then `pass-cli
  logout || true; pass-cli login` before audited commands.
- Byte-verify writes, but `--note "$(cat f)"` strips the trailing
  newline while `item view` re-adds one — naive `cmp` false-negatives.
- Bee wiring: `unstable.proton-pass-cli` (cn); secret in its own
  group-readable agenix file (NOT hermes-bee-env.age — vars filtered);
  session dir restic-covered; the token never enters an agent/gateway
  process.

## Verify

```bash
set -a; . /run/agenix/proton-pass-env; set +a
export PROTON_PASS_KEY_PROVIDER=env
export PROTON_PASS_AGENT_REASON='skill verify: item metadata count only'
export PROTON_PASS_SESSION_DIR="${TMPDIR:-/tmp}/pp-verify-session"
pass-cli login >/dev/null && pass-cli item list Glen --output json | jq '.items | length'
# expect: a JSON line with a count (metadata-only; never secret values)
```
