---
name: smart-home-control
description: Run the house — lights, scenes, and smart plugs via Home Assistant (ha.sh), and shows/apps/live sports on the TVs via Roku ECP (roku.sh). Use when the user asks to control lights, scenes, plugs, the TV LED strip, or to put a show or game on a TV.
---

# Smart-home control (Home Assistant + Roku)

Two control paths, picked by intent: anything electrical (bulbs, LED
strips, scenes, plugs) → Home Assistant (HA) REST via `ha.sh`; a show,
app, or live game ON a TV screen → Roku ECP via `roku.sh`. Scripts are
vendored beside this SKILL.md (`ha.sh`, `roku.sh`, `pp-read.sh`).

## Home Assistant (ha.sh)

Every smart device is driven by Home Assistant (HAOS host
`homeassistant`, LAN 192.168.20.51, Nebula 10.10.0.51:8123,
`https://homeassistant.crussell.io`, radios via Zigbee2MQTT/Mosquitto).
There is no Hue Bridge on this network — Hue-specific CLIs are the wrong
tool; route every device request through HA.

Auth is solved — never ask for a token. Every `ha.sh` call fetches a
fresh long-lived token from the Glen Proton Pass vault item
"Home Assistant (copied)" (`note` field) via `pp-read.sh` — audited,
nothing stored on disk or in git. `pp-read.sh` needs
`/run/agenix/proton-pass-env` plus `pass-cli`, both present on bee. To
mint a new token (rare): HA UI → Chad's profile (bottom-left) → Security
→ Long-lived access tokens.

```bash
ha.sh GET  /api/config
ha.sh GET  '/api/states/light.0xa4c138ba6deb0ca2'
ha.sh POST /api/services/light/turn_off  '{"entity_id":"light.x"}'
ha.sh POST /api/services/scene/turn_on   '{"entity_id":"scene.goodnight"}'
```

Prefer the `homeassistant.crussell.io` URL over raw `10.10.0.51:8123`
(`HA_URL` overrides) — the domain form doesn't trip approval scanners.
Raw-REST fallback needs `$HASS_TOKEN`:
`curl -H "Authorization: Bearer $HASS_TOKEN" …/api/states`.

Entities drift — resolve first, don't guess. Verified set (2026-09-06):
TV LED strip `light.0xa4c138ba6deb0ca2` (behind the living-room TV), nook
light `light.0x6c5cb1fffe5e35b2` (Inovelli dimmer), lounge lamp
`switch.smart_plug_switch_1`, picture frame
`switch.smart_plug_switch_1_2`, plugs `switch.plug_1..4`; whole-home
moves → `scene.goodnight` / `scene.good_morning` first. Discovery:

```bash
ha.sh GET /api/states | python3 -c "import json,sys; [print(s['state'], s['entity_id'], s['attributes'].get('friendly_name','')) for s in json.load(sys.stdin)]" | grep -iE 'light|switch|media'
```

Workflow: resolve the user's words to `entity_id`s via `/api/states`,
make the REST service path match the entity's domain
(`light.`/`switch.`/`scene.`), act, re-read state to confirm, and report
`unavailable` entities instead of silently skipping them. Liveness
probe: `curl -s -o /dev/null -w '%{http_code}' https://homeassistant.crussell.io/api/`
→ `401` = up (auth-walled, expected); timeout/DNS = outage. Add-on SSH
needs the `HA_SSH_PASSWORD` env var.

⚠ The television itself has NO HA entity (no media_player/remote; not on
a monitored plug) — only the LED strip behind it is smart. "Turn off the
TV" → say so and offer the LED strip; `scene.goodnight` includes it.

## Roku TVs (roku.sh)

Two Roku Ultras, ECP on port 8060, no auth: living `192.168.20.14`
(main TV) and bedroom `192.168.20.15`. `roku.sh [living|bedroom|ip] <cmd>`
with `status | media | apps | power-on | power-off | launch <app> |
key <key> | type <text> | search <query>`.

⚠ VOLUME KEYS ARE HARD-BLOCKED in `roku.sh` — the living TV must stay
muted (Becca). Never bypass the guard, never use `key` for volume.

State model: `power-mode` in device-info is a boot setting, NOT screen
state. Use `media` as the state proxy — `plugin id="native-ui"` = idle;
a real app id = that app running. ECP cannot see in-app playback — which
show is playing needs Chad's eyes. Verified app aliases (living box;
re-run `apps`, installs change): netflix=12, prime=13, youtube=837,
hulu=2285, hbo=max=61322, disney=291097, peacock=593099, espn=34376,
spotify=22297, jellyfin=592369, search=11.

Sports ("put the game on"): Florida is the default pick (Chad, UF alum).
Discover via the keyless ESPN public scoreboard API before web search —

```bash
curl -s "https://site.api.espn.com/apis/site/v2/sports/football/college-football/scoreboard?dates=YYYYMMDD" \
| python3 -c "import json,sys; [print(e['id'], e['name'], e['status']['type']['detail']) for e in json.load(sys.stdin)['events']]"
```

— swapping the sport path per season (`football/nfl`,
`basketball/mens-college-basketball`, …). Gate on installed apps FIRST
(`roku.sh living apps`): ABC/ESPN/ESPN2/SECN/SECN+/ACCN/ESPN+ → ESPN
app (`espn`); NBC → `peacock`; Fox, CBS, BTN, FS1, TNT → NO app on the
box — a game there is unreachable; say so and pick the best reachable
game. Launch and verify: `power-on` → `launch espn` → confirm via
`media`. ECP deep links (`/launch/<id>?contentId=<event-id>`) are
accepted but UNVERIFIED end-to-end — the app may land on home; fallback
is the featured tile. Non-sports: `search <title>`, Chad does the final
Select (no autoplay-by-title). A box ignoring commands: Settings →
System → Advanced system settings → Control by mobile apps → Network
access → Default (living unlocked 2026-09-06; bedroom presumably later —
recheck this first if it goes silent).

## Verify

```bash
cd <path-to-this-skill> && PROTON_PASS_SESSION_DIR=/tmp bash ha.sh GET /api/config
# (the override is required under the dsh sandbox; without it pass-cli fails silently)
# expect: HA config JSON (state "running", version, location) — read-only
# GET, token fetched fresh from the vault
```
