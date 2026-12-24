"""Validate Bubblebox profiles, lock files and the optional Justfile version pin."""

import pathlib
import re
import tomllib
from pathlib import Path


unit_suffixes = (".service", ".timer", ".path", ".socket", ".target", ".mount", ".slice", ".scope")


def resolve_included_packages(
    root: Path, p: Path, seen: set[Path], errors: list[str]
) -> set[str]:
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
        pkgs |= resolve_included_packages(root, rp.parent / inc, seen, errors)
    return pkgs


def check_profiles(
    root: Path, meta_ips: dict[str, str], meta_lan_ips: dict[str, str], errors: list[str]
) -> None:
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

        resolved_pkgs = resolve_included_packages(root, profile_path, set(), errors)
        if lock is not None:
            check_lock(rel_bdir, lock, resolved_pkgs, errors)
        check_files(bdir, rel_bdir, profile.get("files", []), errors)
        check_units(bdir, rel_bdir, profile.get("units", []), errors)
        check_quadlets(bdir, rel_bdir, profile.get("quadlets", []), errors)
        check_secrets(bdir, rel_bdir, profile.get("secrets", []), errors)
        check_vars(rel_bdir, profile.get("vars", {}), meta_ips, meta_lan_ips, errors)

        print(
            f"    {rel_bdir}: profile.toml{' & profile.lock' if needs_lock else ''} valid "
            f"({len(resolved_pkgs)} pkgs, {len(profile.get('files', []))} [[files]], {len(profile.get('units', []))} [[units]], "
            f"{len(profile.get('quadlets', []))} [[quadlets]], {len(profile.get('secrets', []))} [[secrets]], no orphans)"
        )


def check_lock(rel_bdir: Path, lock: dict, resolved_pkgs: set[str], errors: list[str]) -> None:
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


def check_files(bdir: Path, rel_bdir: Path, entries: list[dict], errors: list[str]) -> None:
    declared_files: set[pathlib.PurePosixPath] = set()
    declared_file_dirs: set[pathlib.PurePosixPath] = set()
    for entry in entries:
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


def check_units(bdir: Path, rel_bdir: Path, entries: list[dict], errors: list[str]) -> None:
    declared_units: set[str] = set()
    for entry in entries:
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


def check_quadlets(bdir: Path, rel_bdir: Path, entries: list[dict], errors: list[str]) -> None:
    declared_quadlets: set[str] = set()
    for entry in entries:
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


def check_secrets(bdir: Path, rel_bdir: Path, entries: list[dict], errors: list[str]) -> None:
    for entry in entries:
        name = entry.get("name")
        src = entry.get("src")
        if not name or not src:
            errors.append(f"{rel_bdir}/profile.toml: [[secrets]] entry missing name or src: {entry}")
            continue
        if not src.startswith(("~", "$")):
            target = (bdir / src).resolve()
            if not target.is_file():
                errors.append(f"{rel_bdir}/profile.toml: [[secrets]] src not found: {src}")


def check_vars(
    rel_bdir: Path, vars_entries: dict, meta_ips: dict[str, str],
    meta_lan_ips: dict[str, str], errors: list[str],
) -> None:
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


def check_version(root: Path, errors: list[str]) -> None:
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
