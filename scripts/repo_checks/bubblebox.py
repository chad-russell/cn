"""Validate Bubblebox profiles, lock files and the optional Justfile version pin."""

import re
import tomllib
from collections.abc import Iterator
from pathlib import Path, PurePosixPath


UNIT_SUFFIXES = (".service", ".timer", ".path", ".socket", ".target", ".mount", ".slice", ".scope")


def read_toml(root: Path, path: Path, errors: list[str]) -> dict | None:
    if not path.is_file():
        errors.append(f"{path.relative_to(root)}: missing required file")
        return None
    try:
        return tomllib.loads(path.read_text(encoding="utf-8"))
    except tomllib.TOMLDecodeError as exc:
        errors.append(f"{path.relative_to(root)}: invalid TOML: {exc}")
        return None


def resolve_included_packages(root: Path, path: Path, profile: dict, errors: list[str]) -> set[str]:
    """Lock roots include named imports and packages from every transitive include."""
    seen = {path.resolve()}

    def collect(directory: Path, doc: dict) -> set[str]:
        packages = set(doc.get("packages", []))
        packages.update(item["name"] for item in doc.get("imports", []) if item.get("name"))
        for include in doc.get("include", []):
            target = (directory / include).resolve()
            if target in seen:
                continue
            seen.add(target)
            if not target.is_file():
                errors.append(f"{directory / include}: included profile not found")
                continue
            child = read_toml(root, target, errors)
            if child is not None:
                packages.update(collect(target.parent, child))
        return packages

    return collect(path.resolve().parent, profile)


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
        profile = read_toml(root, profile_path, errors)
        lock = read_toml(root, bdir / "profile.lock", errors) if needs_lock else None
        if profile is None:
            continue

        resolved_pkgs = resolve_included_packages(root, profile_path, profile, errors)
        if lock is not None:
            check_lock(rel_bdir, lock, resolved_pkgs, errors)
        check_files(bdir, rel_bdir, profile.get("files", []), errors)
        check_units(bdir, rel_bdir, profile.get("units", []), errors)
        check_quadlets(bdir, rel_bdir, profile.get("quadlets", []), errors)
        check_secrets(bdir, rel_bdir, profile.get("secrets", []), errors)
        check_vars(rel_bdir, profile.get("vars", {}), meta_ips, meta_lan_ips, errors)

        counts = ", ".join(
            f"{len(profile.get(key, []))} [[{key}]]" for key in ("files", "units", "quadlets", "secrets")
        )
        print(
            f"    {rel_bdir}: profile.toml{' & profile.lock' if needs_lock else ''} valid "
            f"({len(resolved_pkgs)} pkgs, {counts}, no orphans)"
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


def profile_files(directory: Path) -> Iterator[Path]:
    """Include symlinks even when they point at directories."""
    if directory.is_dir():
        for path in sorted(directory.rglob("*")):
            if path.is_symlink() or not path.is_dir():
                yield path.relative_to(directory)


def check_files(bdir: Path, rel_bdir: Path, entries: list[dict], errors: list[str]) -> None:
    declared_files: set[PurePosixPath] = set()
    declared_file_dirs: set[PurePosixPath] = set()
    for entry in entries:
        rel = entry.get("src") or entry.get("dst")
        if not rel:
            errors.append(f"{rel_bdir}/profile.toml: [[files]] entry missing dst/src: {entry}")
            continue
        norm_rel = PurePosixPath(rel)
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

    for path in profile_files(bdir / "files"):
        if path in declared_files or path in declared_file_dirs:
            continue
        if declared_file_dirs.isdisjoint(path.parents):
            errors.append(f"{rel_bdir}/files/{path}: orphan file not declared in {rel_bdir}/profile.toml")


def check_units(bdir: Path, rel_bdir: Path, entries: list[dict], errors: list[str]) -> None:
    declared_units: set[str] = set()
    for entry in entries:
        name = entry.get("name")
        if not name:
            errors.append(f"{rel_bdir}/profile.toml: [[units]] entry missing name: {entry}")
            continue
        filename = name if name.endswith(UNIT_SUFFIXES) else f"{name}.service"
        declared_units.add(filename)
        target = bdir / "units" / filename
        if not target.is_file():
            errors.append(f"{rel_bdir}/profile.toml: [[units]] unit file not found: units/{filename}")

    for path in profile_files(bdir / "units"):
        if path.as_posix() not in declared_units:
            errors.append(f"{rel_bdir}/units/{path}: orphan unit not declared in {rel_bdir}/profile.toml")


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

    for path in profile_files(bdir / "quadlets"):
        if path.as_posix() not in declared_quadlets:
            errors.append(f"{rel_bdir}/quadlets/{path}: orphan quadlet not declared in {rel_bdir}/profile.toml")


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
    if not justfile_path.is_file():
        return
    just_text = justfile_path.read_text(encoding="utf-8")
    m_just = re.search(r'^\s*bubblebox_version\s*:=\s*"([^"]+)"', just_text, re.MULTILINE)
    if not m_just:
        print("    bubblebox version: hosts/think/Justfile has no bubblebox_version pin (skipped)")
        return
    if not bubblebox_nix_path.is_file():
        errors.append("pkgs/bubblebox/default.nix: missing file for bubblebox_version parity check")
        return

    just_ver = m_just.group(1)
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
