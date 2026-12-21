# Home Assistant on HAOS

Home Assistant runs on a dedicated Home Assistant OS host on the LAN.

## Host Details

- **LAN IP:** `192.168.20.51`
- **Nebula IP:** `10.10.0.51`
- **OS:** Home Assistant OS 17.2
- **Home Assistant Core:** `2026.4.2` at the time this doc was written
- **Primary URL:** `https://homeassistant.crussell.io`
- **Local URL:** `http://homeassistant.local:8123`

## Operational Model

- Home Assistant Core and Supervisor run on HAOS.
- Add-ons are managed as Supervisor apps.
- The main operational entrypoints are:
  - Home Assistant UI/API over HTTPS
  - Terminal & SSH add-on over SSH on `192.168.20.51:22`

Important distinction:

- SSH lands in the `Advanced SSH & Web Terminal` add-on container, not directly on the HAOS host.
- `ha` commands inside that shell need an explicit Supervisor token when run non-interactively.
- Use `login` from an interactive shell if host-level commands are required.

## SSH Access

The current SSH path is via the `Advanced SSH & Web Terminal` add-on.

- **Host:** `192.168.20.51`
- **Username:** `hassio`
- **Password:** configured in the add-on UI, not stored in this repo

Interactive SSH example:

```bash
ssh hassio@192.168.20.51
```

SSH username: `hassio`; password is configured in the add-on UI and should not be committed here.

Repo helpers:

```bash
# Open an SSH session
hosts/homeassistant/scripts/ha-ssh.sh

# Run Supervisor-backed HA CLI commands remotely
hosts/homeassistant/scripts/ha-supervisor.sh apps list --raw-json
```

Environment variables supported by the helper scripts:

- `HA_HAOS_HOST` - defaults to `192.168.20.51`
- `HA_HAOS_USER` - defaults to `hassio`
- `HA_SSH_PASSWORD` - optional; if set, scripts can authenticate non-interactively

## Agent API Access (REST login flow)

No long-lived `HA_TOKEN` is deployed to agent shells. To get one, use the REST auth flow with the "Home Assistant (copied)" login in Proton Pass (Glen vault, readable on bee):

```bash
# 1. Start a login flow — client_id/redirect_uri may be any URL
curl -s -X POST http://10.10.0.51:8123/auth/login_flow \
  -H 'Content-Type: application/json' \
  -d '{"client_id":"https://agent-bee.internal.crussell.io/","handler":["homeassistant",null],"redirect_uri":"https://agent-bee.internal.crussell.io/"}'
# 2. Submit credentials — the step-2 body needs client_id again,
#    or HA rejects it with "required key not provided @ data['client_id']"
curl -s -X POST http://10.10.0.51:8123/auth/login_flow/<flow_id> \
  -H 'Content-Type: application/json' \
  -d '{"client_id":"https://agent-bee.internal.crussell.io/","username":"...","password":"..."}'
# 3. Exchange the returned auth code for a ~30-minute access token
curl -s -X POST http://10.10.0.51:8123/auth/token \
  -d 'grant_type=authorization_code&client_id=https://agent-bee.internal.crussell.io/&code=<auth_code>'
```

Reading/writing automations (HA 2026.4: the `config/automation/config/list` websocket command no longer exists):

- Read one: websocket `automation/config` with `{"entity_id": ...}`, or REST `GET /api/config/automation/config/<id>` (the id is the automation entity's `attributes.id`).
- Create/update: `POST /api/config/automation/config/<new-or-existing-id>` with the config JSON — the same undocumented API the HA frontend uses; new automations appear live without a reload. Configs use the plural keys `triggers`/`conditions`/`actions`.
- Clean up afterwards: the login flow leaves a refresh token behind — websocket `auth/refresh_tokens` lists them (match by `client_id`), then `auth/delete_refresh_token` with `refresh_token_id` revokes it (and kills its access tokens).

## Supervisor CLI From SSH

The SSH add-on container exposes the Supervisor token at:

- `/run/s6/container_environment/SUPERVISOR_TOKEN`

Manual pattern:

```bash
TOKEN=$(cat /run/s6/container_environment/SUPERVISOR_TOKEN)
ha --api-token "$TOKEN" apps list --raw-json
ha --api-token "$TOKEN" apps info core_mosquitto --raw-json
ha --api-token "$TOKEN" apps logs 45df7312_zigbee2mqtt
```

Useful add-on slugs:

- `a0d7b954_ssh` - Advanced SSH & Web Terminal
- `core_mosquitto` - Mosquitto broker
- `45df7312_zigbee2mqtt` - Zigbee2MQTT
- `core_openthread_border_router` - OpenThread Border Router
- `core_matter_server` - Matter Server

## Troubleshooting Workflow

### 1. Confirm the scope of the outage

From an external machine with a Home Assistant long-lived token:

```bash
curl -s "https://homeassistant.crussell.io/api/states" \
  -H "Authorization: Bearer $HA_TOKEN" | \
  jq '{total:length, unavailable:([.[] | select(.state=="unavailable")] | length)}'
```

If needed, use the HA websocket API for richer diagnostics such as:

- `config/entity_registry/list`
- `config_entries/get`
- `repairs/list_issues`
- `system_log/list`

### 2. Check Supervisor app state

```bash
hosts/homeassistant/scripts/ha-supervisor.sh apps list --raw-json | jq '.data.addons[] | {slug,state}'
```

For radio-related outages, inspect at least:

- `core_mosquitto`
- `45df7312_zigbee2mqtt`
- `core_openthread_border_router`
- `core_matter_server`

### 3. Check app config and logs

```bash
hosts/homeassistant/scripts/ha-supervisor.sh apps info 45df7312_zigbee2mqtt --raw-json
hosts/homeassistant/scripts/ha-supervisor.sh apps logs 45df7312_zigbee2mqtt

hosts/homeassistant/scripts/ha-supervisor.sh apps info core_openthread_border_router --raw-json
hosts/homeassistant/scripts/ha-supervisor.sh apps logs core_openthread_border_router
```

Key indicators:

- MQTT disconnects or repeated reconnects
- Zigbee2MQTT `Failed to start zigbee-herdsman`
- Zigbee2MQTT `HOST_FATAL_ERROR` / `EZSP` startup failures
- OTBR `RCP failure detected`
- Matter loaded but one or more devices still unavailable

### 4. Verify serial devices and stable paths

On the HA shell:

```bash
ls -l /dev/serial/by-id
ls -l /dev/ttyACM*
lsusb
```

Never trust `/dev/ttyACM0` and `/dev/ttyACM1` to stay stable across reboots.

Prefer these stable by-id paths:

- Zigbee coordinator:
  - `/dev/serial/by-id/usb-ITEAD_SONOFF_Zigbee_3.0_USB_Dongle_Plus_V2_20230605142145-if00`
- Thread RCP:
  - `/dev/serial/by-id/usb-Nabu_Casa_ZBT-2_DCB4D910D158-if00`

### 5. Audit radio port assignments

```bash
hosts/homeassistant/scripts/ha-radio-audit.sh
```

This checks for:

- unstable `/dev/ttyACM*` or `/dev/ttyUSB*` paths
- Zigbee2MQTT and OTBR using the same device
- Zigbee2MQTT pointed at the ZBT-2
- OTBR pointed at the Sonoff coordinator

## Known Pitfalls

- Public Home Assistant REST auth does not grant direct access to Supervisor endpoints such as `/api/hassio/*`.
- Non-interactive `ha` CLI calls from the SSH add-on return `unauthorized` unless `--api-token "$SUPERVISOR_TOKEN"` is passed explicitly.
- The web terminal has limited scrollback, so long logs are easier to inspect over SSH.
- `binary_sensor.zigbee2mqtt_bridge_connection_state` reflects whether the Zigbee2MQTT bridge is online in MQTT and is a useful quick health signal.

## Radio Configuration Rules

- Use `/dev/serial/by-id/...` for all serial radios.
- Do not configure Zigbee2MQTT or OTBR to use `/dev/ttyACM0`, `/dev/ttyACM1`, `/dev/ttyUSB0`, or `/dev/ttyUSB1`.
- Keep Zigbee2MQTT on the Sonoff coordinator.
- Keep OTBR on the ZBT-2.

This prevents the specific reboot-induced port renumbering failure documented in `incidents/2026-04-14-zigbee-thread-serial-port-collision.md`.

## Nebula VPN

Home Assistant connects to the Nebula overlay mesh via a standalone Docker container (not a Supervisor add-on, due to Supervisor s6-overlay conflicts).

- **Nebula IP:** `10.10.0.51`
- **Container:** `nebula` (standalone, `--restart=always`)
- **Image:** `nebula-standalone` (Alpine + Nebula v1.12.0 with certs baked in)
- **Certs source:** `nebula/pki/homeassistant.{crt,key}` + `ca.crt` in the repo
- **Add-on source:** `hosts/homeassistant/addons/nebula/` (Dockerfile, config, entrypoint)

Deploy or update:

```bash
HA_SSH_PASSWORD=<pw> hosts/homeassistant/scripts/deploy-nebula-addon.sh
```

Verify from the SSH add-on:

```bash
ping -c 3 10.10.0.6
```

Check container:

```bash
sudo docker logs nebula
sudo docker ps --filter name=nebula
```

PKI files in the repo:

- `nebula/pki/homeassistant.crt` (public cert)
- `nebula/pki/homeassistant.key.age` (encrypted private key)

## Related Files

- `hosts/homeassistant/incidents/2026-04-14-zigbee-thread-serial-port-collision.md`
- `hosts/homeassistant/scripts/ha-ssh.sh`
- `hosts/homeassistant/scripts/ha-supervisor.sh`
- `hosts/homeassistant/scripts/ha-radio-audit.sh`
