#!/usr/bin/env bash
# forgejo-pr — open/inspect PRs on git.crussell.io without tea.
# The token is the agenix forgejo-token, read over root SSH each run
# and kept in a shell variable only. See SKILL.md for the full story.
set -euo pipefail

API="https://git.crussell.io/api/v1"
SSH_HOST="root@10.10.0.12"   # bee's documented privilege path (agents cannot sudo locally)

die() { echo "pr.sh: $*" >&2; exit 1; }

token() {
  local t
  t=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$SSH_HOST" \
      'cat /run/agenix/forgejo-token' 2>/dev/null \
      | sed 's/^FORGEJO_TOKEN=//' | tr -d '\r\n') \
    || die "cannot read the forgejo token over root SSH ($SSH_HOST) — see SKILL.md"
  [ "${#t}" -ge 20 ] || die "token read came back implausibly short — refusing to use it"
  printf '%s' "$t"
}

api() { # api METHOD endpoint [json-file]
  local method=$1 endpoint=$2 body=${3:-} t
  t=$(token)
  if [ -n "$body" ]; then
    curl -sS -X "$method" \
      -H "Authorization: token $t" -H "Content-Type: application/json" \
      --data-binary "@$body" "$API/$endpoint"
  else
    curl -sS -X "$method" \
      -H "Authorization: token $t" "$API/$endpoint"
  fi
}

usage() {
  cat <<'EOF'
usage: pr.sh open <head-branch> <title> <body-file> [base] [owner/repo]
       pr.sh list [owner/repo]
       pr.sh view <nr> [owner/repo]
       pr.sh ci   <nr> [owner/repo]

defaults: base=main, repo=chad/hod. The head branch must be pushed.
EOF
  exit 2
}

CMD=${1:-}; [ $# -ge 1 ] || usage; shift

case "$CMD" in
  open)
    [ $# -ge 3 ] || usage
    head=$1 title=$2 bodyfile=$3 base=${4:-main} repo=${5:-chad/hod}
    [ -f "$bodyfile" ] || die "body file '$bodyfile' not found (write the PR description to a file — bodies must not be empty)"
    tmp1=$(mktemp) tmp2=$(mktemp) tmp3=$(mktemp)
    python3 - "$title" "$bodyfile" <<'PY' > "$tmp1"
import json, sys
title, path = sys.argv[1], sys.argv[2]
body = open(path).read().strip()
if not body:
    sys.exit("PR body must not be empty")
print(json.dumps({"title": title, "body": body}))
PY
    python3 - "$head" "$base" <<'PY' > "$tmp2"
import json, sys
print(json.dumps({"head": sys.argv[1], "base": sys.argv[2]}))
PY
    python3 - "$tmp1" "$tmp2" <<'PY' > "$tmp3"
import json, sys
a, b = (json.load(open(p)) for p in sys.argv[1:3])
a.update(b)
print(json.dumps(a))
PY
    resp=$(api POST "repos/$repo/pulls" "$tmp3")
    rm -f "$tmp1" "$tmp2" "$tmp3"
    printf '%s' "$resp" | python3 -c '
import sys, json
d = json.load(sys.stdin)
if "number" in d:
    print("PR #%s: %s" % (d["number"], d["html_url"]))
else:
    sys.stderr.write("create failed: %s\n" % d.get("message", "?"))
    sys.exit(1)'
    ;;
  list)
    repo=${1:-chad/hod}
    api GET "repos/$repo/pulls?limit=20&state=${LIST_STATE:-open}" | python3 -c '
import sys, json
rows = list(json.load(sys.stdin))
for p in rows:
    print("#%-4s [%s|%s|%s -> %s] %s" % (p["number"], p.get("state","?"),
        p.get("user",{}).get("login","?"), p.get("head",{}).get("ref","?"),
        p.get("base",{}).get("ref","?"), p["title"]))
if not rows:
    print("(no PRs in that state — set LIST_STATE=all to see merged/closed)")'
    ;;
  view)
    [ $# -ge 1 ] || usage
    nr=$1 repo=${2:-chad/hod}
    api GET "repos/$repo/pulls/$nr" | python3 -c '
import sys, json
p = json.load(sys.stdin)
print("#%s %s" % (p["number"], p["title"]))
print("state: %s  merged: %s  head: %s -> base: %s" % (p.get("state"),
    p.get("merged"), p.get("head",{}).get("ref"), p.get("base",{}).get("ref")))
print("url:   %s" % p.get("html_url"))
body = (p.get("body") or "").strip()
print("body:" if body else "body: (EMPTY)")
print(body)'
    ;;
  ci)
    [ $# -ge 1 ] || usage
    nr=$1 repo=${2:-chad/hod}
    sha=$(api GET "repos/$repo/pulls/$nr" | python3 -c 'import sys,json; print(json.load(sys.stdin).get("head",{}).get("sha",""))')
    [ -n "$sha" ] || die "no head sha for PR $nr"
    api GET "repos/$repo/commits/$sha/status" | python3 -c '
import sys, json
d = json.load(sys.stdin)
print("combined: %s" % d.get("state","unknown"))
for s in d.get("statuses", []):
    print("  %s: %s %s" % (s.get("context","?"), s.get("state","?"), s.get("target_url","")))'
    ;;
  *)
    usage
    ;;
esac
