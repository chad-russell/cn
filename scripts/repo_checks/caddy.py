"""Check Caddy hostname coverage in docs/service-map.md and validate route snippets."""

import re
from pathlib import Path


def check_routes(root: Path, meta_ips: dict[str, str], errors: list[str]) -> None:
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

    check_syntax(root, [caddyfile_path] + sorted(routes_dir.rglob("*.caddy")), meta_ips, errors)


def check_syntax(
    root: Path, caddy_files: list[Path], meta_ips: dict[str, str], errors: list[str]
) -> None:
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
