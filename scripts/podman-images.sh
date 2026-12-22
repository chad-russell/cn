#!/usr/bin/env bash
# scripts/podman-images.sh — plan and apply podman image removal, as two separate acts.
#
#   plan        read-only. Writes a manifest: every image with the reason it is
#               kept, proposed for removal, or left for review.
#   apply FILE  removes exactly the images whose manifest line says "remove",
#               after re-checking each one and the storage the plan was written for.
#
# Two commands because deciding what is safe to delete needs context this script
# does not have: an on-demand service with no container while idle, an image
# referenced only in a Nix module. So `plan` proposes only what a rule can
# positively justify and puts everything else on `review` lines, which are kept.
# Read the manifest, change a "review" to "remove" where you know better, and
# run `apply`. `apply` has no policy of its own.
#
# Buckets
#   keep     in-use      a container (running or stopped) uses it
#            declared    a quadlet .container declares it, or it is in the keep file
#            parent      an ancestor of a kept image
#            recent      created less than --recent-days days ago (default 14)
#   remove   dangling    no tags, used by nothing, parent of nothing kept
#            superseded  another tag of the same repository is in use or declared,
#                        and the image came from a registry (a localhost/ build
#                        is only ever reviewed)
#   review   everything else: unused, but no rule can justify deleting it
#
# Usage, from a checkout of this repo on the host:
#   sudo ./scripts/podman-images.sh plan > /tmp/images.plan              # rootful storage
#   ./scripts/podman-images.sh plan --rootless > /tmp/images-rootless.plan
#   ./scripts/podman-images.sh apply /tmp/images.plan [--dry-run]
#   ./scripts/podman-images.sh apply /tmp/images-rootless.plan --rootless
#
# `apply` refuses a manifest written for another host or storage, re-checks every
# image at apply time, and never passes --force to podman: if podman refuses an
# image, that image stays.
#
# The keep file (scripts/podman-images.keep beside this script, one reference per
# line) is for images that nothing on the host shows an interest in, such as an
# on-demand service that has no container while idle.

set -euo pipefail

usage() { sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; }
die() {
    echo "podman-images: $*" >&2
    exit 2
}
host_name() { # `hostname` is missing from some minimal PATHs (the CI runner's, for one)
    cat /proc/sys/kernel/hostname 2>/dev/null || hostname
}

command=""
rootless=0
dry_run=0
recent_days=14
args=()
while (($#)); do
    case "$1" in
        plan | apply)
            [[ -z "$command" ]] || die "one command at a time"
            command="$1"
            ;;
        --rootless) rootless=1 ;;
        --dry-run) dry_run=1 ;;
        --recent-days)
            recent_days="${2:?--recent-days needs a number of days}"
            shift
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        -*)
            die "unknown option: $1"
            ;;
        *)
            args+=("$1")
            ;;
    esac
    shift
done
[[ -n "$command" ]] || {
    usage >&2
    exit 2
}
[[ "$recent_days" =~ ^[0-9]+$ ]] || die "--recent-days needs a whole number of days, got '$recent_days'"

if ((rootless)); then
    # Root's podman sees the rootful storage, not the user's.
    ((EUID != 0)) || die "--rootless must run as the user who owns the storage, not root"
    quadlet_dir="${XDG_CONFIG_HOME:-$HOME/.config}/containers/systemd"
else
    ((EUID == 0)) || die "rootful images live in root's storage: run with sudo, or pass --rootless"
    quadlet_dir=/etc/containers/systemd
fi
keep_file="${PODMAN_IMAGES_KEEP_FILE:-$(dirname "$(readlink -f "$0")")/podman-images.keep}"

read -r driver graphroot <<<"$(podman info --format '{{.Store.GraphDriverName}} {{.Store.GraphRoot}}')"
[[ -n "$graphroot" ]] || die "could not read podman's storage location"

image_ids=()
declare -A img_size img_created img_tags img_parent
declare -A hard_keep kept_repo listed

load_images() {
    # `podman images -q --no-trunc` prints "sha256:<id>"; `podman inspect` prints
    # the bare id. Normalize both, or nothing ever matches.
    local id created size tags parent raw
    image_ids=()
    while IFS= read -r raw; do image_ids+=("${raw#sha256:}"); listed["${raw#sha256:}"]=1; done < <(podman images -q --no-trunc | sort -u)
    ((${#image_ids[@]})) || return 0
    while IFS='|' read -r id created size tags parent; do
        [[ -n "$id" ]] || continue
        id="${id#sha256:}"
        listed["$id"]=1
        img_created["$id"]="$created"
        img_size["$id"]="$size"
        img_tags["$id"]="$tags"
        img_parent["$id"]="${parent#sha256:}"
    done < <(
        podman inspect --format '{{.Id}}|{{.Created}}|{{.Size}}|{{json .RepoTags}}|{{.Parent}}' "${image_ids[@]}"
    )
}

tags_of() { # one tag per line; nothing for an untagged image
    printf '%s\n' "${img_tags[$1]:-}" | tr -d '[]"' | tr ',' '\n' | sed '/^null$/d; /^$/d'
}

# Reasons an image must stay, whatever a manifest says.
compute_hard_keeps() {
    local id cid ref p created depth
    local container_ids=() refs=()
    hard_keep=()

    mapfile -t container_ids < <(podman ps -aq --no-trunc)
    for cid in "${container_ids[@]}"; do
        id="$(podman inspect --format '{{.Image}}' "$cid")"
        hard_keep["${id#sha256:}"]="in-use"
    done

    if [[ -d "$quadlet_dir" ]]; then
        while IFS= read -r ref; do refs+=("$ref"); done < <(
            grep -hE '^Image=' "$quadlet_dir"/*.container 2>/dev/null | cut -d= -f2- | tr -d "\"'" | sort -u
        )
    fi
    if [[ -f "$keep_file" ]]; then
        while IFS= read -r ref; do refs+=("$ref"); done < <(
            sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$keep_file" | grep -v '^$' || true
        )
    fi
    for ref in ${refs[@]+"${refs[@]}"}; do
        id="$(podman image inspect --format '{{.Id}}' "$ref" 2>/dev/null || true)"
        [[ -n "$id" ]] || {
            echo "note: $ref is declared but not present locally" >&2
            continue
        }
        id="${id#sha256:}"
        [[ -n "${hard_keep[$id]:-}" ]] || hard_keep["$id"]="declared"
    done

    for id in "${!hard_keep[@]}"; do
        p="${img_parent[$id]:-}"
        depth=0
        while [[ -n "$p" && -z "${hard_keep[$p]:-}" ]] && ((depth < 100)); do
            hard_keep["$p"]="parent"
            p="${img_parent[$p]:-}"
            depth=$((depth + 1))
        done
    done

    local cutoff=$(( $(date +%s) - recent_days * 86400 ))
    for id in "${image_ids[@]}"; do
        [[ -n "${img_size[$id]:-}" ]] || continue # listed, but no record: nothing to reason about
        [[ -z "${hard_keep[$id]:-}" ]] || continue
        created="$(date -d "${img_created[$id]%%.*}" +%s 2>/dev/null || true)"
        [[ -n "$created" ]] || continue
        if ((created >= cutoff)); then hard_keep["$id"]="recent"; fi
    done

    # Repositories that are wanted here: any other tag of these is a leftover.
    kept_repo=()
    local tag
    for id in "${!hard_keep[@]}"; do
        case "${hard_keep[$id]}" in
            in-use | declared) ;;
            *) continue ;;
        esac
        while IFS= read -r tag; do kept_repo["${tag%:*}"]=1; done < <(tags_of "$id")
    done
}

bucket_of() { # prints "<bucket> <reason>"
    local id="$1" list tag first
    if [[ -n "${hard_keep[$id]:-}" ]]; then
        echo "keep ${hard_keep[$id]}"
        return
    fi
    list="$(tags_of "$id")"
    if [[ -z "$list" ]]; then
        echo "remove dangling"
        return
    fi
    first="${list%%$'\n'*}"
    if [[ "$first" == localhost/* ]]; then
        echo "review local-build"
        return
    fi
    for tag in $list; do
        if [[ -n "${kept_repo[${tag%:*}]:-}" ]]; then
            echo "remove superseded"
            return
        fi
    done
    echo "review unused"
}

do_plan() {
    load_images
    compute_hard_keeps
    local id bucket reason line total=0
    local -a keep_lines=() remove_lines=() review_lines=()
    local -A count=()
    for id in "${image_ids[@]}"; do
        if [[ -z "${img_size[$id]:-}" ]]; then
            # Listed by podman, but no inspectable record: nothing is known
            # about it, so it stays and is said so.
            review_lines+=("review $id 0 - unknown-record []")
            count["review/unknown-record"]=$((${count["review/unknown-record"]:-0} + 1))
            echo "note: $id is listed by podman but has no inspectable record; left on review" >&2
            continue
        fi
        read -r bucket reason <<<"$(bucket_of "$id")"
        line="$bucket $id ${img_size[$id]} ${img_created[$id]%% *} $reason ${img_tags[$id]}"
        case "$bucket" in
            keep) keep_lines+=("$line") ;;
            remove)
                remove_lines+=("$line")
                total=$((total + img_size[$id]))
                ;;
            review) review_lines+=("$line") ;;
        esac
        count["$bucket/$reason"]=$((${count["$bucket/$reason"]:-0} + 1))
    done

    echo "# podman-images manifest v1"
    echo "host: $(host_name)"
    echo "driver: $driver"
    echo "storage: $graphroot"
    echo "created: $(date +%Y-%m-%dT%H:%M:%S%z)"
    cat <<'EOF'
#
# `apply FILE` deletes exactly the lines that start with "remove", after
# re-checking each image. Nothing else in this file is acted on.
#   keep <id> <size> <created> <reason> <tags>    kept by a rule
#   remove ...                                    will be deleted
#   review ...                                    unused but unjustified: kept
# To delete a reviewed image, change its "review" to "remove" and leave a note
# after a "#". To keep a proposed one, change "remove" to "keep".
EOF
    ((${#keep_lines[@]})) && printf '%s\n' "${keep_lines[@]}" | sort -k5,5 -k3,3nr
    ((${#remove_lines[@]})) && printf '%s\n' "${remove_lines[@]}" | sort -k5,5 -k3,3nr
    ((${#review_lines[@]})) && printf '%s\n' "${review_lines[@]}" | sort -k5,5 -k3,3nr

    {
        echo "podman-images plan: ${#image_ids[@]} images in $graphroot ($driver)"
        for reason in "${!count[@]}"; do echo "  ${reason//\//  }  ${count[$reason]}"; done | sort
        echo "  remove: ${#remove_lines[@]} images, $(numfmt --to=iec "$total") virtual"
        echo "'apply' acts only on remove lines; review lines are kept unless you change them"
    } >&2
}

remove_image() { # no --force anywhere: if podman refuses, the image stays
    local id="$1" tag list=() err
    # Untag by name first: an image with several tags can only lose them that way.
    while IFS= read -r tag; do list+=("$tag"); done < <(tags_of "$id")
    if ((${#list[@]})); then
        podman rmi "${list[@]}" >/dev/null 2>&1 || true
    fi
    if podman image inspect "$id" >/dev/null 2>&1; then
        if ! err="$(podman rmi "$id" 2>&1 >/dev/null)"; then
            echo "podman refused ${img_tags[$id]:-$id}: ${err%%$'\n'*}" >&2
            return 1
        fi
    fi
}

do_apply() {
    local file="${args[0]:-}"
    [[ -n "$file" ]] || die "usage: $0 apply FILE"
    [[ -f "$file" ]] || die "no such manifest: $file"
    local line id label removed=0 skipped=0 gone=0
    local m_host="" m_driver="" m_storage=""
    local -a todo=() unique=()
    local -A seen=()
    while IFS= read -r line; do
        case "$line" in
            'host: '*) m_host="${line#host: }" ;;
            'driver: '*) m_driver="${line#driver: }" ;;
            'storage: '*) m_storage="${line#storage: }" ;;
            'remove '*)
                read -r _ id _ <<<"$line"
                todo+=("$id")
                ;;
        esac
    done <"$file"
    [[ -n "$m_host" && -n "$m_driver" && -n "$m_storage" ]] || die "not a podman-images manifest: $file"
    if [[ "$m_host" != "$(host_name)" || "$m_driver" != "$driver" || "$m_storage" != "$graphroot" ]]; then
        die "manifest was written for $m_host, $m_driver $m_storage -- this is $(host_name), $driver $graphroot"
    fi
    for id in ${todo[@]+"${todo[@]}"}; do
        [[ "$id" =~ ^[0-9a-f]{64}$ ]] || die "bad image id on a remove line: '$id'"
        [[ -n "${seen[$id]:-}" ]] && continue
        seen["$id"]=1
        unique+=("$id")
    done
    ((${#unique[@]})) || {
        echo "nothing to remove: no remove lines in $file"
        return 0
    }

    load_images
    compute_hard_keeps
    for id in "${unique[@]}"; do
        label="${img_tags[$id]:-$id}"
        [[ "$label" != "[]" && "$label" != "null" && -n "$label" ]] || label="${id:0:12}"
        if [[ -z "${img_size[$id]:-}" ]]; then
            if [[ -n "${listed[$id]:-}" ]]; then
                echo "skip    $label: listed by podman but no inspectable record"
                skipped=$((skipped + 1))
            else
                echo "gone    $label: already removed"
                gone=$((gone + 1))
            fi
            continue
        fi
        if [[ -n "${hard_keep[$id]:-}" ]]; then
            echo "skip    $label: now ${hard_keep[$id]}"
            skipped=$((skipped + 1))
            continue
        fi
        if ((dry_run)); then
            echo "would remove $label"
            removed=$((removed + 1))
            continue
        fi
        if remove_image "$id"; then
            echo "removed $label"
            removed=$((removed + 1))
        else
            skipped=$((skipped + 1))
        fi
    done
    if ((dry_run)); then
        echo "dry run: $removed would be removed, $skipped skipped, $gone already gone"
        return 0
    fi
    echo "removed $removed, skipped $skipped, already gone $gone"
    # A re-check keeping something is worth a non-zero exit; re-applying a
    # manifest that already ran is not.
    [[ "$skipped" == 0 ]] || exit 1
}

case "$command" in
    plan) do_plan ;;
    apply) do_apply ;;
esac
