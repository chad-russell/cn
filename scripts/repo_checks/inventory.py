"""Check Git, agenix and Nebula inventories against the files on disk."""

import json
import re
import subprocess
from pathlib import Path


def tracked_files(root: Path, *patterns: str) -> list[str]:
    result = subprocess.run(
        ["git", "ls-files", "--", *patterns], cwd=root, check=True, capture_output=True, text=True
    )
    return [line for line in result.stdout.splitlines() if line.strip()]


def check_results(root: Path, errors: list[str]) -> None:
    tracked_results = tracked_files(root, "result", "result-*", "*/result", "*/result-*")
    for path in tracked_results:
        errors.append(f"{path}: tracked Nix result symlink/path must not be committed")
    if not tracked_results:
        print("    git: no tracked result/result-* paths")


def check_secrets(root: Path, errors: list[str]) -> None:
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


def host_addresses(root: Path) -> tuple[dict[str, str], dict[str, str]]:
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
    return meta_ips, meta_lan_ips


def check_pki(root: Path, meta_ips: dict[str, str], errors: list[str]) -> None:
    pki_dir = root / "nebula" / "pki"
    for plain_key in tracked_files(root, "nebula/pki/*.key"):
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
