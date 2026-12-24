"""Validate agent skill references, repo paths and Markdown links."""

import os
import pathlib
import re
from pathlib import Path

from .inventory import tracked_files


def skill_names(skill_root: pathlib.Path) -> set:
    return {d.name for d in skill_root.iterdir() if d.is_dir()} if skill_root.is_dir() else set()


def check_skills(root: Path, errors: list[str]) -> None:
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


def check_paths(root: Path, errors: list[str]) -> None:
    tracked = tracked_files(root)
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
