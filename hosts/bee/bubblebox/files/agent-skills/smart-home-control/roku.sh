#!/run/current-system/sw/bin/bash
# roku.sh — Roku ECP control (port 8060, no auth) for the hermes-bee agent.
# Targets: living (default, 192.168.20.14) | bedroom (192.168.20.15) | <ip>
#
# ⚠ VOLUME KEYS ARE HARD-BLOCKED. The living-room TV is kept muted (Becca
# sleeps); agent actions must never change volume. Do not remove the guard.
#
# Usage:
#   roku.sh [target] status            # device-info XML
#   roku.sh [target] media             # current media-player state
#   roku.sh [target] apps              # installed app list (id -> name)
#   roku.sh [target] power-on
#   roku.sh [target] power-off         # discrete off (PowerOn is discrete on)
#   roku.sh [target] launch <app>      # app id or alias (netflix, youtube, ...)
#   roku.sh [target] key <key>         # arbitrary keypress (Home, Select, ...)
#   roku.sh [target] type <text>       # types text char-by-char (Lit_ keypresses)
#   roku.sh [target] search <query>    # opens Roku Search and types the query
set -euo pipefail

TARGET="living"
case "${1:-}" in
  living|bedroom) TARGET="$1"; shift ;;
  *[0-9]*) if [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then TARGET="$1"; shift; fi ;;
esac

case "$TARGET" in
  living)  IP="192.168.20.14" ;;
  bedroom) IP="192.168.20.15" ;;
  *)       IP="$TARGET" ;;
esac
URL="http://$IP:8060"

cmd="${1:?usage: roku.sh [living|bedroom|ip] status|media|apps|power-on|power-off|launch|key|type|search}"
[ $# -gt 0 ] && shift

# ── volume guard — never send volume keys to any Roku ──
case "$*" in
  *[Vv]olume*)
    echo "roku.sh: BLOCKED volume keypress (TV must stay muted)" >&2
    exit 2 ;;
esac

# app aliases (ids VERIFIED via 'apps' on the living-room Ultra 2026-09-06; re-run 'apps' to extend)
resolve_app() {
  case "$1" in
    netflix)   echo 12 ;;
    prime)     echo 13 ;;
    youtube)   echo 837 ;;
    hulu)      echo 2285 ;;
    hbo|max)   echo 61322 ;;
    disney)    echo 291097 ;;
    peacock)   echo 593099 ;;
    espn)      echo 34376 ;;
    spotify)   echo 22297 ;;
    jellyfin)  echo 592369 ;;
    search)    echo 11 ;;
    *)         echo "$1" ;;
  esac
}

enc() { python3 -c "import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1]))" "$1"; }

case "$cmd" in
  status)    exec curl -sS -m 5 "$URL/query/device-info" ;;
  media)     exec curl -sS -m 5 "$URL/query/media-player" ;;
  apps)      exec curl -sS -m 5 "$URL/query/apps" ;;
  power-on)  exec curl -sS -m 5 -X POST "$URL/keypress/PowerOn" ;;
  power-off) exec curl -sS -m 5 -X POST "$URL/keypress/PowerOff" ;;
  launch)
    app="${1:?launch needs an app id or alias (netflix/youtube/search or numeric id)}"
    exec curl -sS -m 5 -X POST "$URL/launch/$(resolve_app "$app")" ;;
  key)
    k="${1:?key needs a name, e.g. Home Select Back Fwd Rev Play Up Down}"
    exec curl -sS -m 5 -X POST "$URL/keypress/$k" ;;
  type)
    t="${1:?type needs text}"
    for (( i=0; i<${#t}; i++ )); do
      c="${t:$i:1}"
      curl -sS -m 5 -o /dev/null -X POST "$URL/keypress/Lit_$(enc "$c")"
      sleep 0.25
    done
    echo "typed ${#t} chars" ;;
  search)
    q="${*:?search needs a query}"
    curl -sS -m 5 -o /dev/null -X POST "$URL/launch/12"
    sleep 3                       # let the search app open and focus its input
    exec "$0" "$TARGET" type "$q" ;;
  *)
    echo "roku.sh: unknown command '$cmd'" >&2; exit 1 ;;
esac
