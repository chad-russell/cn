#!/usr/bin/env bash
# Automated repository hygiene checks (run by .forgejo/workflows/ci.yml).
#
# Checks:
#   1. No tracked Nix `result` / `result-*` symlinks or paths in git.
#   2. Secrets parity: every secrets/*.age file is registered in
#      secrets/secrets.nix AND documented in secrets/README.md (no missing
#      or phantom entries in either file).
#   2b. Nebula PKI parity: no tracked plaintext *.key, every nebula/pki/*.crt
#      has a matching *.key.age registered in nebula/pki/secrets.nix, every
#      host cert verifies against ca.crt, and host cert overlay IPs match
#      lib/host-meta.nix 1-to-1 (no missing, duplicate, or stale IPs).
#   3. Bubblebox profile integrity: profile.toml and profile.lock parse as
#      valid TOML, every [[files]] / [[units]] entry resolves to an existing
#      path under files/ or units/, no orphan files/units exist on disk
#      outside profile.toml declarations (respecting kind = "dir"), and any
#      [vars] `<host>.nebula` / `<host>.lan` entries match lib/host-meta.nix.
#   3b. Agent skills: frontmatter `name` matches the directory, description
#      present, and skills referenced as `<name>` skill exist on every host
#      the referencing skill is installed on (docs/agent-skills.md).
#   4. Caddy route parity & syntax: every hostname declared in
#      hosts/bees/caddy/Caddyfile, hosts/bees/caddy/routes/**/*.caddy, and
#      hosts/gateway/caddy.nix appears in docs/service-map.md; Caddyfile and
#      route snippets have balanced braces and valid @<host>.nebula@/@registry@
#      placeholders against lib/host-meta.nix.
#   5. Bubblebox version parity: when `bubblebox_version` is pinned in
#      hosts/think/Justfile, it matches `version` in pkgs/bubblebox/default.nix.
#   6. Dangling paths: every repo-relative path in a tracked doc, comment,
#      or quadlet, and every relative Markdown link, resolves to a tracked
#      file or directory.
#   7. Python syntax check (py_compile) on all tracked *.py scripts.
#   8. ShellCheck (warning severity) passes on scripts/*.sh,
#      scripts/tests/*.sh and scripts/tests/stub/podman,
#      nebula/scripts/*.sh, hosts/homeassistant/scripts/*.sh,
#      hosts/think/wycliffe-vpn/connect.sh, and shell scripts under
#      hosts/think/bubblebox/files/.local/bin/.
#   9. scripts/podman-images.sh (the only script here that deletes anything)
#      passes its end-to-end rig against the stub podman in scripts/tests/.
#
# Invoke locally:
#   nix develop -c ./scripts/check-repo.sh

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

for cmd in git just nebula-cert python3 shellcheck; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "ERROR: required command '$cmd' not found on PATH." >&2
    echo "Run via: nix develop -c ./scripts/check-repo.sh" >&2
    exit 1
  fi
done

echo "==> Running structural repo hygiene checks..."
python3 - "$REPO_ROOT" <<'PY'
import json
import os
import pathlib
import re
import subprocess
import sys
import tomllib

root = pathlib.Path(sys.argv[1])
errors: list[str] = []

# ── 1. Tracked Nix result symlinks ───────────────────────────────────
ls_res = subprocess.run(
    ["git", "-C", str(root), "ls-files", "--", "result", "result-*", "*/result", "*/result-*"],
    check=True,
    capture_output=True,
    text=True,
)
tracked_results = [line for line in ls_res.stdout.splitlines() if line.strip()]
for path in tracked_results:
    errors.append(f"{path}: tracked Nix result symlink/path must not be committed")
if not tracked_results:
    print("    git: no tracked result/result-* paths")

# ── 2. Secrets parity ────────────────────────────────────────────────
secrets_dir = root / "secrets"
disk_secrets = {p.name for p in secrets_dir.glob("*.age")}

secrets_nix_text = (secrets_dir / "secrets.nix").read_text(encoding="utf-8")
nix_secrets: set[str] = set()
for line in secrets_nix_text.splitlines():
    code = line.split("#", 1)[0]
    for match in re.finditer(r'"([^"]+\.age)"\s*\.\s*publicKeys\b', code):
        nix_secrets.add(match.group(1))

readme_text = (secrets_dir / "README.md").read_text(encoding="utf-8")
readme_secrets: set[str] = set()
in_inventory = False
for line in readme_text.splitlines():
    if re.match(r"^##\s+Inventory\b", line):
        in_inventory = True
        continue
    if in_inventory and line.startswith("## "):
        break
    if not in_inventory or not line.lstrip().startswith("|"):
        continue
    cells = [c.strip() for c in line.strip().strip("|").split("|")]
    if not cells or cells[0].startswith("---") or cells[0].lower().startswith("file "):
        continue
    first_cell = cells[0]
    for match in re.finditer(r"`([A-Za-z0-9._-]+\.age)`", first_cell):
        readme_secrets.add(match.group(1))

for missing in sorted(disk_secrets - nix_secrets):
    errors.append(f"secrets/{missing}: present on disk but missing from secrets/secrets.nix")
for phantom in sorted(nix_secrets - disk_secrets):
    errors.append(f"secrets/secrets.nix: phantom entry '{phantom}' has no matching secrets/*.age file")

for missing in sorted(disk_secrets - readme_secrets):
    errors.append(f"secrets/{missing}: present on disk but missing from secrets/README.md Inventory table")
for phantom in sorted(readme_secrets - disk_secrets):
    errors.append(f"secrets/README.md: phantom entry '{phantom}' has no matching secrets/*.age file")

print(f"    secrets: {len(disk_secrets)} .age files verified against secrets.nix and README.md")

# ── 2b. Nebula PKI parity (certs, encrypted keys, CA verify, host-meta IPs) ─
pki_dir = root / "nebula" / "pki"
ls_plain_keys = subprocess.run(
    ["git", "-C", str(root), "ls-files", "--", "nebula/pki/*.key"],
    check=True,
    capture_output=True,
    text=True,
)
for plain_key in [line for line in ls_plain_keys.stdout.splitlines() if line.strip()]:
    errors.append(f"{plain_key}: plaintext Nebula private key must never be committed")

crt_stems = {p.stem for p in pki_dir.glob("*.crt")}
key_age_files = {p.name for p in pki_dir.glob("*.key.age")}
key_age_stems = {name.removesuffix(".key.age") for name in key_age_files}

for missing in sorted(crt_stems - key_age_stems):
    errors.append(f"nebula/pki/{missing}.crt: missing matching {missing}.key.age")
for missing in sorted(key_age_stems - crt_stems):
    errors.append(f"nebula/pki/{missing}.key.age: missing matching {missing}.crt")

pki_secrets_nix_text = (pki_dir / "secrets.nix").read_text(encoding="utf-8")
pki_nix_keys: set[str] = set()
for line in pki_secrets_nix_text.splitlines():
    code = line.split("#", 1)[0]
    for match in re.finditer(r'"([^"]+\.key\.age)"\s*\.\s*publicKeys\b', code):
        pki_nix_keys.add(match.group(1))

for missing in sorted(key_age_files - pki_nix_keys):
    errors.append(f"nebula/pki/{missing}: present on disk but missing from nebula/pki/secrets.nix")
for phantom in sorted(pki_nix_keys - key_age_files):
    errors.append(f"nebula/pki/secrets.nix: phantom entry '{phantom}' has no matching file")

host_meta_text = (root / "lib" / "host-meta.nix").read_text(encoding="utf-8")
meta_ips: dict[str, str] = {}
meta_lan_ips: dict[str, str] = {}
current_host = None
for line in host_meta_text.splitlines():
    code = line.split("#", 1)[0]
    m_host = re.match(r"^\s*([A-Za-z0-9_-]+)\s*=\s*\{\s*$", code)
    if m_host:
        current_host = m_host.group(1)
        continue
    if current_host and re.match(r"^\s*\}\s*;\s*$", code):
        current_host = None
        continue
    if current_host:
        m_neb = re.search(r'\bnebula\s*=\s*"([^"]+)"\s*;', code)
        if m_neb:
            meta_ips[current_host] = m_neb.group(1)
        m_lan = re.search(r'\blan\s*=\s*"([^"]+)"\s*;', code)
        if m_lan:
            meta_lan_ips[current_host] = m_lan.group(1)

ca_crt = pki_dir / "ca.crt"
cert_ip_to_file: dict[str, str] = {}
host_cert_count = 0
if not ca_crt.is_file():
    errors.append("nebula/pki/ca.crt: missing CA certificate")
else:
    for crt_path in sorted(pki_dir.glob("*.crt")):
        proc = subprocess.run(
            ["nebula-cert", "print", "-json", "-path", str(crt_path)],
            capture_output=True,
            text=True,
        )
        if proc.returncode != 0:
            errors.append(f"nebula/pki/{crt_path.name}: nebula-cert print failed: {proc.stderr.strip()}")
            continue
        parsed = json.loads(proc.stdout)
        entries = parsed if isinstance(parsed, list) else [parsed]
        for entry in entries:
            details = entry.get("details", {})
            if details.get("isCa"):
                continue
            host_cert_count += 1
            verify = subprocess.run(
                ["nebula-cert", "verify", "-ca", str(ca_crt), "-crt", str(crt_path)],
                capture_output=True,
                text=True,
            )
            if verify.returncode != 0:
                errors.append(
                    f"nebula/pki/{crt_path.name}: failed CA verification: {verify.stderr.strip()}"
                )
            networks = details.get("networks") or []
            if not networks:
                errors.append(f"nebula/pki/{crt_path.name}: host cert has no networks")
                continue
            ip = networks[0].split("/", 1)[0]
            if ip in cert_ip_to_file:
                errors.append(
                    f"nebula/pki/{crt_path.name}: duplicate overlay IP {ip} (already in {cert_ip_to_file[ip]})"
                )
            else:
                cert_ip_to_file[ip] = crt_path.name

    meta_ip_to_host = {ip: host for host, ip in meta_ips.items()}
    for ip, host in sorted(meta_ip_to_host.items()):
        if ip not in cert_ip_to_file:
            errors.append(
                f"nebula/pki: lib/host-meta.nix host '{host}' ({ip}) has no matching host cert in nebula/pki/*.crt"
            )
    for ip, fname in sorted(cert_ip_to_file.items()):
        if ip not in meta_ip_to_host:
            errors.append(
                f"nebula/pki/{fname}: overlay IP {ip} is not declared in lib/host-meta.nix"
            )

print(
    f"    nebula pki: {host_cert_count} host certs verified against ca.crt, secrets.nix, and lib/host-meta.nix"
)

# ── 3. Bubblebox profile.toml + profile.lock + orphan checks ─────────
required_bubblebox_dirs = [
    (root / "hosts" / "bubblebox-shared", False),
    (root / "hosts" / "think" / "bubblebox", True),
    (root / "hosts" / "server-bubblebox", True),
    (root / "hosts" / "bee" / "bubblebox", True),
    (root / "hosts" / "bees" / "bubblebox", True),
    (root / "hosts" / "system-bubblebox", True),
    (root / "hosts" / "bees" / "system-bubblebox", True),
]
bubblebox_dirs = []
for bdir, needs_lock in required_bubblebox_dirs:
    if bdir.is_dir():
        bubblebox_dirs.append((bdir, needs_lock))
    else:
        errors.append(f"bubblebox: required profile directory missing: {bdir.relative_to(root)}")

unit_suffixes = (".service", ".timer", ".path", ".socket", ".target", ".mount", ".slice", ".scope")


def resolve_included_packages(p: pathlib.Path, seen: set[pathlib.Path]) -> set[str]:
    rp = p.resolve()
    if rp in seen:
        return set()
    seen.add(rp)
    if not rp.is_file():
        errors.append(f"{p}: included profile not found")
        return set()
    try:
        parsed = tomllib.loads(rp.read_text(encoding="utf-8"))
    except tomllib.TOMLDecodeError as exc:
        errors.append(f"{rp.relative_to(root)}: invalid TOML: {exc}")
        return set()
    pkgs = set(parsed.get("packages", []))
    for imp in parsed.get("imports", []):
        name = imp.get("name")
        if name:
            pkgs.add(name)
    for inc in parsed.get("include", []):
        pkgs |= resolve_included_packages(rp.parent / inc, seen)
    return pkgs


for bdir, needs_lock in bubblebox_dirs:
    rel_bdir = bdir.relative_to(root)
    profile_path = bdir / "profile.toml"
    lock_path = bdir / "profile.lock"

    profile = None
    lock = None
    check_paths = (profile_path, lock_path) if needs_lock else (profile_path,)
    for path in check_paths:
        if not path.is_file():
            errors.append(f"{path.relative_to(root)}: missing required file")
            continue
        try:
            parsed = tomllib.loads(path.read_text(encoding="utf-8"))
        except tomllib.TOMLDecodeError as exc:
            errors.append(f"{path.relative_to(root)}: invalid TOML: {exc}")
            continue
        if path == profile_path:
            profile = parsed
        else:
            lock = parsed

    if profile is None:
        continue

    resolved_pkgs = resolve_included_packages(profile_path, set())

    if lock is not None:
        lock_roots = set(lock.get("roots", []))
        for missing in sorted(resolved_pkgs - lock_roots):
            errors.append(
                f"{rel_bdir}/profile.lock: missing root '{missing}' declared in profile.toml (including includes)"
            )
        for extra in sorted(lock_roots - resolved_pkgs):
            errors.append(
                f"{rel_bdir}/profile.lock: extra root '{extra}' not declared in profile.toml (including includes)"
            )
        lock_pkgs = lock.get("package", [])
        if resolved_pkgs and not lock_pkgs:
            errors.append(f"{rel_bdir}/profile.lock: no [[package]] entries locked")
        for pkg_entry in lock_pkgs:
            if not pkg_entry.get("name") or not pkg_entry.get("digest"):
                errors.append(
                    f"{rel_bdir}/profile.lock: [[package]] entry missing name or digest: {pkg_entry}"
                )

    declared_files: set[pathlib.PurePosixPath] = set()
    declared_file_dirs: set[pathlib.PurePosixPath] = set()
    files_entries = profile.get("files", [])
    for entry in files_entries:
        rel = entry.get("src") or entry.get("dst")
        if not rel:
            errors.append(f"{rel_bdir}/profile.toml: [[files]] entry missing dst/src: {entry}")
            continue
        norm_rel = pathlib.PurePosixPath(rel)
        target = bdir / "files" / rel
        kind = entry.get("kind", "file")
        if kind == "dir":
            declared_file_dirs.add(norm_rel)
            if not target.is_dir():
                errors.append(f"{rel_bdir}/profile.toml: [[files]] dir not found: files/{rel}")
        else:
            declared_files.add(norm_rel)
            if not target.exists():
                errors.append(f"{rel_bdir}/profile.toml: [[files]] path not found: files/{rel}")

    files_root = bdir / "files"
    if files_root.is_dir():
        for path in sorted(files_root.rglob("*")):
            if path.is_dir() and not path.is_symlink():
                continue
            rel_path = pathlib.PurePosixPath(path.relative_to(files_root).as_posix())
            if rel_path not in declared_files and not any(
                rel_path == d or d in rel_path.parents for d in declared_file_dirs
            ):
                errors.append(
                    f"{rel_bdir}/files/{rel_path}: orphan file not declared in {rel_bdir}/profile.toml"
                )

    declared_units: set[str] = set()
    units_entries = profile.get("units", [])
    for entry in units_entries:
        name = entry.get("name")
        if not name:
            errors.append(f"{rel_bdir}/profile.toml: [[units]] entry missing name: {entry}")
            continue
        filename = name if name.endswith(unit_suffixes) else f"{name}.service"
        declared_units.add(filename)
        target = bdir / "units" / filename
        if not target.is_file():
            errors.append(f"{rel_bdir}/profile.toml: [[units]] unit file not found: units/{filename}")

    units_root = bdir / "units"
    if units_root.is_dir():
        for path in sorted(units_root.rglob("*")):
            if path.is_dir() and not path.is_symlink():
                continue
            rel_unit = path.relative_to(units_root).as_posix()
            if rel_unit not in declared_units:
                errors.append(
                    f"{rel_bdir}/units/{rel_unit}: orphan unit not declared in {rel_bdir}/profile.toml"
                )

    declared_quadlets: set[str] = set()
    quadlets_entries = profile.get("quadlets", [])
    for entry in quadlets_entries:
        name = entry.get("name")
        if not name:
            errors.append(f"{rel_bdir}/profile.toml: [[quadlets]] entry missing name: {entry}")
            continue
        if "content" in entry:
            continue
        rel_q = entry.get("src") or name
        declared_quadlets.add(rel_q)
        target = bdir / "quadlets" / rel_q
        if not target.is_file():
            errors.append(
                f"{rel_bdir}/profile.toml: [[quadlets]] file not found: quadlets/{rel_q}"
            )

    quadlets_root = bdir / "quadlets"
    if quadlets_root.is_dir():
        for path in sorted(quadlets_root.rglob("*")):
            if path.is_dir() and not path.is_symlink():
                continue
            rel_q = path.relative_to(quadlets_root).as_posix()
            if rel_q not in declared_quadlets:
                errors.append(
                    f"{rel_bdir}/quadlets/{rel_q}: orphan quadlet not declared in {rel_bdir}/profile.toml"
                )

    secrets_entries = profile.get("secrets", [])
    for entry in secrets_entries:
        name = entry.get("name")
        src = entry.get("src")
        if not name or not src:
            errors.append(f"{rel_bdir}/profile.toml: [[secrets]] entry missing name or src: {entry}")
            continue
        if not src.startswith(("~", "$")):
            target = (bdir / src).resolve()
            if not target.is_file():
                errors.append(f"{rel_bdir}/profile.toml: [[secrets]] src not found: {src}")

    vars_entries = profile.get("vars", {})
    if isinstance(vars_entries, dict):
        for var_key, var_val in vars_entries.items():
            m_var = re.match(r"^([A-Za-z0-9_-]+)\.(nebula|lan)$", var_key)
            if not m_var:
                continue
            v_host, v_kind = m_var.group(1), m_var.group(2)
            expected_map = meta_ips if v_kind == "nebula" else meta_lan_ips
            if v_host not in expected_map:
                errors.append(
                    f"{rel_bdir}/profile.toml: [vars] '{var_key}' references unknown host/field in lib/host-meta.nix"
                )
            elif var_val != expected_map[v_host]:
                errors.append(
                    f"{rel_bdir}/profile.toml: [vars] '{var_key}' = '{var_val}' != lib/host-meta.nix '{expected_map[v_host]}'"
                )

    print(
        f"    {rel_bdir}: profile.toml{' & profile.lock' if needs_lock else ''} valid "
        f"({len(resolved_pkgs)} pkgs, {len(files_entries)} [[files]], {len(units_entries)} [[units]], "
        f"{len(quadlets_entries)} [[quadlets]], {len(secrets_entries)} [[secrets]], no orphans)"
    )

# ── 3b. Agent skills (docs/agent-skills.md) ──────────────────────────
# Every vendored skill has frontmatter whose `name` matches its directory and
# a non-empty `description`, and a skill that points at another one
# (`<name>` skill) only names skills installed on every host it is on:
# shared skills may reference shared ones; host-only skills may also
# reference that host's skills and tool-bundled ones (modules/*.nix).
shared_skill_root = root / "hosts" / "bubblebox-shared" / "files" / "agent-skills"
host_skill_roots = sorted((root / "hosts").glob("*/bubblebox/files/agent-skills"))
tool_skills = set()
for nix_file in (root / "modules").glob("*.nix"):
    tool_skills |= set(re.findall(r'"\$\{[A-Za-z0-9_-]+\}/skills/([A-Za-z0-9_-]+)"', nix_file.read_text()))


def skill_names(skill_root: pathlib.Path) -> set:
    return {d.name for d in skill_root.iterdir() if d.is_dir()} if skill_root.is_dir() else set()


shared_skills = skill_names(shared_skill_root)
skill_ref_re = re.compile(r"`([a-z0-9-]+)` skill\b|\bskill `([a-z0-9-]+)`")
skill_count = 0
for skill_root, available in [(shared_skill_root, shared_skills)] + [
    (r, shared_skills | skill_names(r) | tool_skills) for r in host_skill_roots
]:
    for skill_dir in sorted(d for d in skill_root.iterdir() if d.is_dir()) if skill_root.is_dir() else []:
        skill_count += 1
        rel_skill = skill_dir.relative_to(root)
        skill_md = skill_dir / "SKILL.md"
        if not skill_md.is_file():
            errors.append(f"{rel_skill}: missing SKILL.md")
            continue
        text = skill_md.read_text(encoding="utf-8")
        fm = re.match(r"^---\n(.*?)\n---\n", text, re.DOTALL)
        if not fm:
            errors.append(f"{rel_skill}/SKILL.md: missing YAML frontmatter")
            continue
        fields = dict(
            (k.strip(), v.strip()) for k, v in
            (line.split(":", 1) for line in fm.group(1).splitlines() if ":" in line and not line.startswith(" "))
        )
        if fields.get("name") != skill_dir.name:
            errors.append(f"{rel_skill}/SKILL.md: frontmatter name '{fields.get('name')}' != directory '{skill_dir.name}'")
        if not fields.get("description"):
            errors.append(f"{rel_skill}/SKILL.md: frontmatter description is empty")
        for f in sorted(skill_dir.rglob("*.md")):
            for lineno, line in enumerate(f.read_text(encoding="utf-8").splitlines(), 1):
                for m in skill_ref_re.finditer(line):
                    ref = m.group(1) or m.group(2)
                    if ref not in available:
                        errors.append(
                            f"{f.relative_to(root)}:{lineno}: references skill '{ref}', "
                            "which is not installed on every host this skill is on"
                        )
print(f"    agent skills: {skill_count} skills, frontmatter and cross-references valid")

# ── 4. Caddy route hostname coverage in docs/service-map.md ──────────
service_map_path = root / "docs" / "service-map.md"
service_map_text = service_map_path.read_text(encoding="utf-8")
caddy_hosts: dict[str, set[str]] = {}


def record_host(hostname: str, source: str) -> None:
    caddy_hosts.setdefault(hostname, set()).add(source)


caddyfile_path = root / "hosts" / "bees" / "caddy" / "Caddyfile"
depth = 0
for line in caddyfile_path.read_text(encoding="utf-8").splitlines():
    code = line.split("#", 1)[0].strip()
    if depth == 0 and code.endswith("{"):
        header = code[:-1].strip()
        if header and not header.startswith("("):
            for tok in re.split(r"[,\s]+", header):
                tok = re.sub(r"^https?://", "", tok.strip())
                if tok:
                    record_host(tok, "hosts/bees/caddy/Caddyfile")
    depth += code.count("{") - code.count("}")

routes_dir = root / "hosts" / "bees" / "caddy" / "routes"
for route_file in sorted(routes_dir.rglob("*.caddy")):
    rel_route = route_file.relative_to(root).as_posix()
    for line in route_file.read_text(encoding="utf-8").splitlines():
        code = line.split("#", 1)[0].strip()
        if not code:
            continue
        m_host = re.match(r"^(?:@[A-Za-z0-9._-]+\s+)?host\s+(.+)$", code)
        if m_host:
            for host in m_host.group(1).split():
                record_host(host, rel_route)
            continue
        m_regex = re.match(r"^(?:@[A-Za-z0-9._-]+\s+)?header_regexp\s+Host\s+(\S+)$", code)
        if m_regex:
            pat = m_regex.group(1)
            pat = re.sub(r"^\^", "", pat)
            pat = re.sub(r"^\(\?[a-zA-Z-]+\)", "", pat)
            pat = re.sub(r"\(:?\[0-9\]\+\)\?\$$", "", pat)
            pat = re.sub(r"\$$", "", pat)
            pat = pat.replace("[^.]+", "*").replace(r"\.", ".")
            if "." in pat and not any(ch in pat for ch in "[]()+?\\^$"):
                record_host(pat, rel_route)

gateway_caddy_path = root / "hosts" / "gateway" / "caddy.nix"
for line in gateway_caddy_path.read_text(encoding="utf-8").splitlines():
    code = line.split("#", 1)[0]
    for match in re.finditer(r'virtualHosts\."([^"]+)"', code):
        record_host(match.group(1), "hosts/gateway/caddy.nix")

if not caddy_hosts:
    errors.append("caddy: parsed 0 route hostnames — check parser regexes")
else:
    for host in sorted(caddy_hosts):
        if f"`{host}`" not in service_map_text:
            sources = ", ".join(sorted(caddy_hosts[host]))
            errors.append(
                f"docs/service-map.md: missing Caddy route hostname '{host}' (declared in {sources})"
            )
    print(f"    service-map: {len(caddy_hosts)} Caddy route hostnames verified against docs/service-map.md")

# ── 4b. Caddyfile & route snippet structural validation ──────────────
# Check balanced braces and validate @<host>.nebula@ / @registry@ placeholders
# against lib/host-meta.nix (catches typos before Caddy container restart).
caddy_files = [caddyfile_path] + sorted(routes_dir.rglob("*.caddy"))
placeholder_re = re.compile(r"@([A-Za-z0-9_.-]+)@")
valid_placeholders = {f"{h}.nebula" for h in meta_ips} | {"registry"}
caddy_syntax_errors = 0
for cf in caddy_files:
    rel_cf = cf.relative_to(root).as_posix()
    brace_depth = 0
    for lineno, line in enumerate(cf.read_text(encoding="utf-8").splitlines(), 1):
        code = line.split("#", 1)[0]
        brace_depth += code.count("{") - code.count("}")
        if brace_depth < 0:
            errors.append(f"{rel_cf}:{lineno}: unexpected closing '}}' in Caddy config")
            caddy_syntax_errors += 1
            brace_depth = 0
        for m_ph in placeholder_re.finditer(code):
            ph = m_ph.group(1)
            if ph not in valid_placeholders:
                errors.append(
                    f"{rel_cf}:{lineno}: unknown fleet placeholder '@{ph}@' (expected @registry@ or @<host>.nebula@)"
                )
                caddy_syntax_errors += 1
    if brace_depth != 0:
        errors.append(f"{rel_cf}: unbalanced braces (final depth {brace_depth})")
        caddy_syntax_errors += 1
if not caddy_syntax_errors:
    print(f"    caddy syntax: {len(caddy_files)} Caddy files passed brace & placeholder checks")

# ── 5. Bubblebox version parity (conditional on Justfile pin) ────────
justfile_path = root / "hosts" / "think" / "Justfile"
bubblebox_nix_path = root / "pkgs" / "bubblebox" / "default.nix"
if justfile_path.is_file():
    just_text = justfile_path.read_text(encoding="utf-8")
    m_just = re.search(r'^\s*bubblebox_version\s*:=\s*"([^"]+)"', just_text, re.MULTILINE)
    if m_just:
        just_ver = m_just.group(1)
        if not bubblebox_nix_path.is_file():
            errors.append("pkgs/bubblebox/default.nix: missing file for bubblebox_version parity check")
        else:
            nix_text = bubblebox_nix_path.read_text(encoding="utf-8")
            m_nix = re.search(r'^\s*version\s*=\s*"([^"]+)"\s*;', nix_text, re.MULTILINE)
            if not m_nix:
                errors.append("pkgs/bubblebox/default.nix: could not parse version for bubblebox_version parity check")
            elif m_nix.group(1) != just_ver:
                errors.append(
                    f"bubblebox version mismatch: hosts/think/Justfile has '{just_ver}' "
                    f"but pkgs/bubblebox/default.nix has '{m_nix.group(1)}'"
                )
            else:
                print(f"    bubblebox version: hosts/think/Justfile and pkgs/bubblebox/default.nix match ({just_ver})")
    else:
        print("    bubblebox version: hosts/think/Justfile has no bubblebox_version pin (skipped)")

# ── 6. Dangling repo paths in docs and comments ──────────────────────
# Any repo-relative path written in a tracked text file (docs, Nix/shell
# comments, quadlets) must exist, and so must every relative Markdown
# link target. Catches docs that outlive the files they describe.
ls_all = subprocess.run(
    ["git", "-C", str(root), "ls-files"], check=True, capture_output=True, text=True
)
tracked = [p for p in ls_all.stdout.splitlines() if p]
tracked_set = set(tracked)
tracked_dirs = {str(pathlib.PurePosixPath(p).parent) for p in tracked}
for p in tracked:
    for parent in pathlib.PurePosixPath(p).parents:
        tracked_dirs.add(str(parent))

text_suffixes = (".md", ".nix", ".sh", ".container", ".network", ".volume", ".caddy", ".yml", ".toml", ".py")
top_dirs = "docs|hosts|modules|scripts|lib|pkgs|nebula|secrets|\\.forgejo"
path_re = re.compile(rf"(?<![\w./~-])((?:{top_dirs})/[A-Za-z0-9_.@/-]*[A-Za-z0-9_-])")
md_link_re = re.compile(r"\]\(([^)#\s]+)(?:#[^)]*)?\)")


def path_exists(rel: str) -> bool:
    rel = rel.rstrip("/")
    return rel in tracked_set or rel in tracked_dirs


# Agent skills (docs/agent-skills.md) name files relative to their own skill
# dir (e.g. the logs skill's scripts/ helper); accept those as well as repo
# paths.
skill_dir_re = re.compile(r"^(hosts/(?:[^/]+/)*files/agent-skills/[^/]+)/")


def skill_dir_of(rel_file: str):
    m = skill_dir_re.match(rel_file)
    return m.group(1) if m else None


dangling = 0
for rel_file in tracked:
    if not rel_file.endswith(text_suffixes) and pathlib.PurePosixPath(rel_file).name not in ("Caddyfile", "Justfile"):
        continue
    if rel_file.startswith("hosts/think/bubblebox/files/") or rel_file.endswith(".lock"):
        continue
    text = (root / rel_file).read_text(encoding="utf-8", errors="replace")
    skill_dir = skill_dir_of(rel_file)
    for lineno, line in enumerate(text.splitlines(), 1):
        for match in path_re.finditer(line):
            cand = match.group(1)
            # Brace/glob forms (`rustfs.{nix,container}`, `routes/**`) are
            # left to readers; only check concrete paths.
            if re.match(r"\.?/?[{*<]", line[match.end():]):
                continue
            # `scripts/` and `lib/` are common in other repos' paths too
            # (an app's `node scripts/x.mjs`): only check this repo's kinds.
            if cand.startswith(("scripts/", "lib/")) and not cand.endswith((".sh", ".nix", ".py")):
                continue
            if skill_dir and path_exists(f"{skill_dir}/{cand}"):
                continue
            if not path_exists(cand):
                errors.append(f"{rel_file}:{lineno}: dangling repo path '{cand}'")
                dangling += 1
        if rel_file.endswith(".md"):
            for match in md_link_re.finditer(line):
                target = match.group(1)
                if re.match(r"^[a-z]+:", target) or target.startswith("/"):
                    continue
                resolved = os.path.normpath(os.path.join(os.path.dirname(rel_file), target))
                if not path_exists(resolved):
                    errors.append(f"{rel_file}:{lineno}: broken Markdown link '{target}'")
                    dangling += 1
if not dangling:
    print(f"    paths: repo paths and Markdown links resolve in {len(tracked)} tracked files")

if errors:
    for err in errors:
        print(f"ERROR: {err}", file=sys.stderr)
    sys.exit(1)
PY

echo "==> Running Python syntax check (py_compile) on tracked *.py files..."
mapfile -t py_files < <(git ls-files '*.py')
if [[ ${#py_files[@]} -gt 0 ]]; then
  py_cache_dir="$(mktemp -d)"
  trap 'rm -rf "$py_cache_dir"' EXIT
  PYTHONPYCACHEPREFIX="$py_cache_dir" python3 -m py_compile "${py_files[@]}"
  echo "    python: ${#py_files[@]} scripts compiled cleanly"
fi

echo "==> Running shellcheck -S warning on repo shell scripts..."
shopt -s nullglob
scripts=(
  scripts/*.sh
  scripts/tests/*.sh
  scripts/tests/stub/podman
  nebula/scripts/*.sh
  hosts/homeassistant/scripts/*.sh
  hosts/think/wycliffe-vpn/connect.sh
)
for bin_script in hosts/think/bubblebox/files/.local/bin/*; do
  [[ -f "$bin_script" ]] || continue
  if head -c 256 "$bin_script" | tr -d '\0' | awk 'NR==1 && /^#!.*(\/|[[:space:]])(ba|da|k)?sh([[:space:]]|$)/ {found=1} END {exit !found}'; then
    scripts+=("$bin_script")
  fi
done
if [[ ${#scripts[@]} -eq 0 ]]; then
  echo "ERROR: no shell scripts matched for shellcheck" >&2
  exit 1
fi
shellcheck -S warning "${scripts[@]}"
echo "    shellcheck: ${#scripts[@]} scripts passed (-S warning)"

echo "==> Validating Justfiles..."
just --justfile hosts/think/Justfile --list >/dev/null
echo "    just: hosts/think/Justfile parsed cleanly"

echo "==> Testing scripts/podman-images.sh against the stub podman..."
# The rig refuses to run unless the stub is the `podman` on PATH, so this can
# never reach a real storage. Show everything on failure, the summary on success.
rig_log="$(mktemp)"
trap 'rm -rf -- "${rig_log:?}" ${py_cache_dir:+"$py_cache_dir"}' EXIT
if scripts/tests/podman-images.sh scripts/podman-images.sh >"$rig_log" 2>&1; then
  echo "    podman-images: $(grep -c '^  ok ' "$rig_log") checks passed against the stub"
else
  cat "$rig_log" >&2
  echo "ERROR: the podman-images rig failed (scripts/tests/podman-images.sh)" >&2
  exit 1
fi

echo "All repo checks passed."
