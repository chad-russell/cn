#!/usr/bin/env bash
# scripts/tests/podman-images.sh — exercises scripts/podman-images.sh end to end
# against stub/podman, which stands in for podman with a plain-text state file.
# Nothing here can reach a real storage: the stub is first on PATH, and the
# test refuses to run unless `podman` resolves to that exact file.
#
# Run by scripts/check-repo.sh, or directly:
#   scripts/tests/podman-images.sh scripts/podman-images.sh
set -euo pipefail

S="$(readlink -f "${1:?usage: $0 <path to scripts/podman-images.sh>}")"
here="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
export PATH="$here/stub:$PATH"
export STUB_STATE="$T/state" STUB_GRAPHROOT="$T/storage/graph" STUB_DRIVER=overlay
export XDG_CONFIG_HOME="$T/xdg" PODMAN_IMAGES_KEEP_FILE="$T/keep"

# The script under test calls whatever `podman` is on PATH. Make sure that is
# the stub and nothing else, or refuse to run: a test that reaches the real
# podman is exactly the accident this rig exists to make impossible.
stub="$(command -v podman || true)"
if [[ "$stub" != "$here/stub/podman" ]]; then
    echo "refusing to run: podman on PATH is '${stub:-not found}', expected $here/stub/podman" >&2
    exit 2
fi
if [[ "$(podman info --format '{{.Store.GraphDriverName}} {{.Store.GraphRoot}}' 2>/dev/null)" != "overlay $STUB_GRAPHROOT" ]]; then
    echo "refusing to run: podman on PATH did not answer as the stub" >&2
    exit 2
fi

h() { local s="$1"; while ((${#s} < 64)); do s="0$s"; done; echo "$s"; }
A=$(h 1) P=$(h 2) X=$(h 3) U=$(h 4) U2=$(h 5) R=$(h 6) R2=$(h 7) N=$(h 8) D=$(h 9) K=$(h 10) D2=$(h 11) M=$(h 12)
old="2026-10-01T00:00:00"
new="$(date -u +%Y-%m-%dT%H:%M:%S)"

fresh() {
    rm -rf "$T"
    mkdir -p "$T/xdg/containers/systemd" "$T/storage"
    cat >"$STUB_STATE" <<EOF
image $A $old 2000 ghcr.io/x/app:v2 $P
image $P $old 1000 ghcr.io/x/app:v1 -
image $X $old 1500 ghcr.io/x/app:v0 $U2
image $U $old 300 - -
image $U2 $old 400 - -
image $R $old 5000 localhost/foo:1 -
image $R2 $old 600 ghcr.io/y/app:1 -
image $N $new 700 - -
image $D $old 800 ghcr.io/d/app:v1 -
image $K $old 900 docker.io/k/img:latest -
image $D2 $old 850 ghcr.io/d/app:v0 -
image $M $old 2000 ghcr.io/m/a:1,ghcr.io/m/a:2 -
container c1 $A
EOF
    printf 'Image=ghcr.io/d/app:v1\n' >"$T/xdg/containers/systemd/d.container"
    printf '# a comment\n\ndocker.io/k/img:latest\n' >"$T/keep"
}
count_images() { grep -c '^image ' "$STUB_STATE" || true; }
has_image() { grep -q "^image $1 " "$STUB_STATE"; }

fails=0
rc=0
run() { rc=0; bash "$S" "$@" >"$T/out" 2>"$T/err" || rc=$?; }
check() { if eval "$1"; then echo "  ok    $2"; else echo "  FAIL  $2"; fails=$((fails + 1)); fi; }
section() { echo "== $*"; }

section "1. plan classifies every image (12 images)"
fresh
run plan --rootless
check '[[ $rc == 0 ]]' "exit 0"
cp "$T/out" "$T/plan"
check "grep -q '^keep $A .* in-use ' '$T/plan'" "in-use: image behind a running container"
check "grep -q '^keep $P .* parent ' '$T/plan'" "parent: ancestor of an in-use image wins over superseded"
check "grep -q '^keep $N .* recent ' '$T/plan'" "recent: created today"
check "grep -q '^keep $D .* declared ' '$T/plan'" "declared: quadlet Image="
check "grep -q '^keep $K .* declared ' '$T/plan'" "declared: keep file"
check "grep -q '^remove $X .* superseded ' '$T/plan'" "superseded: old tag of an in-use repository"
check "grep -q '^remove $D2 .* superseded ' '$T/plan'" "superseded: old tag of a declared repository"
check "grep -q '^remove $U .* dangling ' '$T/plan'" "dangling: untagged, used by nothing"
check "grep -q '^remove $U2 .* dangling ' '$T/plan'" "dangling: parent of a non-kept image is not kept"
check "grep -q '^review $R .* local-build ' '$T/plan'" "review: localhost build"
check "grep -q '^review $R2 .* unused ' '$T/plan'" "review: unused, no kept sibling"
check "grep -q '^review $M .* unused ' '$T/plan'" "review: multi-tag unused image"
check "grep -qx 'storage: $T/storage/graph' '$T/plan'" "manifest records the storage"
check "grep -qx \"host: $(cat /proc/sys/kernel/hostname)\" '$T/plan'" "manifest records the host"
check "grep -q 'remove: 4 images' '$T/err'" "summary counts 4 proposed"
check '[[ $(count_images) == 12 ]]' "plan deleted nothing"

section "2. apply --dry-run removes nothing"
run apply "$T/plan" --rootless --dry-run
check '[[ $rc == 0 ]]' "exit 0"
check '[[ $(grep -c "^would remove" "$T/out") == 4 ]]' "4 would be removed"
check '[[ $(count_images) == 12 ]]' "nothing deleted"

section "3. apply removes exactly the remove lines"
run apply "$T/plan" --rootless
check '[[ $rc == 0 ]]' "exit 0"
check "! has_image $X && ! has_image $D2 && ! has_image $U && ! has_image $U2" "the 4 proposed are gone"
check 'has_image $A && has_image $P && has_image $R && has_image $R2 && has_image $N && has_image $D && has_image $K && has_image $M' "everything else stays"
check '[[ $(count_images) == 8 ]]' "8 images left"

section "3b. applying the same manifest again is a clean no-op"
cp "$T/plan" "$T/plan-again"
run apply "$T/plan-again" --rootless
check '[[ $rc == 0 ]]' "exit 0"
check "grep -q 'already gone 4' '$T/out'" "reports the 4 as already gone"
check '[[ $(count_images) == 8 ]]' "nothing changed"

section "4. a promoted review line is removed; the other review line stays"
sed -i "s/^review $R2 /remove $R2 # retired app, nothing in the repo references it/" "$T/plan"
run apply "$T/plan" --rootless
check '[[ $rc == 0 ]]' "exit 0"
check '! has_image $R2' "promoted image removed (note after # tolerated)"
check 'has_image $R' "unpromoted review image kept"

section "5. a manifest for another storage is refused"
fresh
run plan --rootless
cp "$T/out" "$T/plan2"
sed -i 's|^storage: .*|storage: /somewhere/else|' "$T/plan2"
run apply "$T/plan2" --rootless
check '[[ $rc == 2 ]]' "exit 2"
check "grep -q 'manifest was written for' '$T/err'" "says why"
check '[[ $(count_images) == 12 ]]' "nothing deleted"

section "6. a manifest for another host is refused"
fresh
run plan --rootless
cp "$T/out" "$T/plan3"
sed -i 's/^host: .*/host: elsewhere/' "$T/plan3"
run apply "$T/plan3" --rootless
check '[[ $rc == 2 ]]' "exit 2"
check '[[ $(count_images) == 12 ]]' "nothing deleted"

section "7. re-check at apply time: an image that became in-use is skipped, and so is its new parent"
fresh
run plan --rootless
cp "$T/out" "$T/plan4"
echo "container c2 $X" >>"$STUB_STATE"
run apply "$T/plan4" --rootless
check '[[ $rc == 1 ]]' "exit 1 (something was skipped)"
check 'has_image $X' "now-in-use image kept"
check 'has_image $U2' "its parent kept"
check '! has_image $U && ! has_image $D2' "the others still removed"
check "grep -q 'now in-use' '$T/out'" "reported"

section "8. re-check at apply time: an image that became declared is skipped"
fresh
run plan --rootless
cp "$T/out" "$T/plan5"
printf 'Image=ghcr.io/d/app:v0\n' >"$T/xdg/containers/systemd/d2.container"
run apply "$T/plan5" --rootless
check 'has_image $D2' "newly declared image kept"
check "grep -q 'now declared' '$T/out'" "reported"

section "9. a malformed remove line is refused before anything happens"
fresh
run plan --rootless
cp "$T/out" "$T/plan6"
sed -i "s/^remove $U .*/remove not-an-id/" "$T/plan6"
run apply "$T/plan6" --rootless
check '[[ $rc == 2 ]]' "exit 2"
check '[[ $(count_images) == 12 ]]' "nothing deleted"

section "10. demoting a remove line to keep protects it; no remove lines is a no-op"
fresh
run plan --rootless
cp "$T/out" "$T/plan7"
sed -i "s/^remove $X /keep $X /" "$T/plan7"
run apply "$T/plan7" --rootless
check 'has_image $X' "demoted image kept"
check '! has_image $U2' "others still removed"
sed -i 's/^remove /keep /' "$T/plan7"
run apply "$T/plan7" --rootless
check '[[ $rc == 0 && $(count_images) == 9 ]]' "no remove lines: exit 0, nothing changes"

section "11. an image with several tags is fully removed when promoted"
fresh
run plan --rootless
cp "$T/out" "$T/plan8"
sed -i "s/^review $M /remove $M /" "$T/plan8"
run apply "$T/plan8" --rootless
check '! has_image $M' "both tags and the image are gone"

section "12. guards"
run plan
check '[[ $rc == 2 && -s "$T/err" ]]' "rootful without root: exit 2"
run plan --bogus
check '[[ $rc == 2 ]]' "unknown option: exit 2"
run
check '[[ $rc == 2 ]]' "no command: usage, exit 2"
run apply /nonexistent
check '[[ $rc == 2 ]]' "missing manifest: exit 2"
if /run/wrappers/bin/sudo -n true 2>/dev/null; then
    rc=0
    /run/wrappers/bin/sudo -n env PATH="$PATH" STUB_STATE="$STUB_STATE" STUB_GRAPHROOT="$STUB_GRAPHROOT" STUB_DRIVER=overlay bash "$S" plan --rootless >/dev/null 2>"$T/err" || rc=$?
    if [[ $rc == 2 ]]; then
        echo "  ok     --rootless as root: exit 2"
    else
        echo "  FAIL   --rootless as root: expected exit 2, got $rc"
        fails=$((fails + 1))
    fi
else
    echo "  skip   --rootless as root (no passwordless sudo here)"
fi

section "13. a declared reference that is not present locally is a note, not a failure"
fresh
echo 'ghcr.io/gone/img:latest' >>"$T/keep"
run plan --rootless
check '[[ $rc == 0 ]]' "exit 0"
check "grep -q 'not present locally' '$T/err'" "noted on stderr"

section "14. an image podman lists but cannot inspect is kept and reported"
fresh
echo "ghost $(h 99)" >>"$STUB_STATE"
run plan --rootless
cp "$T/out" "$T/plan9"
check '[[ $rc == 0 ]]' "exit 0"
check "grep -q '^review $(h 99) 0 - unknown-record ' '$T/plan9'" "left on review with reason unknown-record"
check "grep -q 'no inspectable record' '$T/err'" "noted on stderr"
run apply "$T/plan9" --rootless
check 'has_image $A' "apply still only touches remove lines"
sed -i "s/^review $(h 99) /remove $(h 99) /" "$T/plan9"
run apply "$T/plan9" --rootless
check '[[ $rc == 1 ]]' "a promoted unknown-record line is skipped, not treated as gone (exit 1)"
check "grep -q 'no inspectable record' '$T/out'" "says so"

echo
if ((fails)); then echo "$fails CHECK(S) FAILED"; exit 1; fi
echo "all checks passed"
