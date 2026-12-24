"""Each checked item owns its table cells, optional notification and failure state."""

from dataclasses import dataclass, field
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
from urllib.request import Request, urlopen


@dataclass(frozen=True)
class Result:
    cells: tuple[str, ...]
    update: str = ""
    unreachable: bool = False


@dataclass
class Section:
    title: str
    headers: tuple[str, ...]
    rows: list[Result] = field(default_factory=list)
    skipped: str = ""
    details: list[str] = field(default_factory=list)

    def display(self) -> None:
        if self.title:
            print(f"\n### {self.title}\n")
        if self.skipped:
            print(f"Skipped: {self.skipped}")
            return
        table = [self.headers, *(row.cells for row in self.rows)]
        widths = [max(map(len, column)) for column in zip(*table, strict=True)]
        table.insert(1, tuple("-" * width for width in widths))
        for row in table:
            print("| " + " | ".join(cell.ljust(w) for cell, w in zip(row, widths)) + " |")
        if self.details:
            print("\nStale bubblebox packages:")
            print(*self.details, sep="\n")


def notify(updates: list[str], env_file: Path) -> None:
    noun = "update" if len(updates) == 1 else "updates"
    title = f"cn: {len(updates)} upstream {noun} available"
    body = "\n".join([*updates, "<https://git.crussell.io/chad/cn/actions>"])
    helper = shutil.which("homelab-notify") or "/run/current-system/sw/bin/homelab-notify"
    if os.access(helper, os.X_OK):
        subprocess.run([helper, "--severity", "info", "--env-file", env_file, title, body], check=True)
        return

    url = os.environ.get("DISCORD_WEBHOOK_URL")
    if not url and env_file.is_file():
        # Accept simple KEY=value and export KEY="value" without executing the file.
        for line in env_file.read_text().splitlines():
            key, _, value = line.strip().removeprefix("export ").partition("=")
            if key == "DISCORD_WEBHOOK_URL":
                parts = shlex.split(value, comments=True)
                url = parts[0] if parts else None
    if not url:
        raise ValueError(f"DISCORD_WEBHOOK_URL not set (checked {env_file}).")
    content = f"📦 **{title}**\n{body}"
    if len(content) > 1990:
        content = content[:1987] + "..."
    data = json.dumps({"content": content}).encode()
    with urlopen(Request(url, data=data, headers={"Content-Type": "application/json"}), timeout=20):
        pass
