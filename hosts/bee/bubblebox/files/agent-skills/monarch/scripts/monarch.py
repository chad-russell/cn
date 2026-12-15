#!/usr/bin/env python3
"""monarch — read-only CLI over Monarch Money, for agents and humans.

ARCHITECTURE: this file contains NO Monarch logic. Every command imports its
implementation from the monarch-mcp-server clone (robcerda/monarch-mcp-server
at ~/Code/monarch-mcp-server) and calls the tool function directly — no MCP
server, no JSON-RPC. The clone owns auth (session blob at
~/.monarch-mcp-server/token), the May-2026 api.monarch.com compat layer
(monarch_auth.py), and the GraphQL queries. When Monarch changes their API,
`git pull && uv sync` in the clone is the fix.

RUN: use the launcher vendored beside this file,

    ~/.agents/skills/monarch/scripts/monarch <command> …

It is exactly:

    SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \\
    MONARCH_MCP_READ_ONLY=1 \\
    uv run --locked --project /home/crussell/Code/monarch-mcp-server \\
        python ~/.agents/skills/monarch/scripts/monarch.py "$@"

Nothing is installed to ~/.local/bin or PATH on purpose: the CLI only needs
to be reachable by the agent that loaded this skill, and nothing on this box
should exist outside nix or git (this skill dir is vendored in the cn repo).

SSL_CERT_FILE is mandatory on NixOS (uv-managed cpython defaults to
/etc/ssl/cert.pem, which does not exist here — every call would die
CERTIFICATE_VERIFY_FAILED). MONARCH_MCP_READ_ONLY=1 keeps the import-time
MCP registration read-only; this CLI additionally never wires any mutating
function, so it is read-only by construction.

OUTPUT: every command prints the tool's JSON envelope, indented:
  - list-style tools: {"tool","args","count","total_count","truncated","data":[…]}
  - scalar tools: the domain JSON directly — read obj.get("data", obj).
  - "error": true envelopes go to stderr with exit code 1.

AUTH FAILURES (401s, "Authentication needed"): the session cookie died.
Refresh: paste the browser `Cookie` request header from a logged-in
app.monarch.com tab into a FILE (never a terminal — it truncates ~1024
chars), then run `uv run --project ~/Code/monarch-mcp-server python
login_setup.py` (choice 1 = cookie). Non-destructive: the old session is
kept until the new one verifies. No CLI restart needed.
"""

from __future__ import annotations

import argparse
import asyncio
import calendar
import importlib
import json
import logging
import sys
from dataclasses import dataclass, field
from typing import Any, Callable, Optional


# ── command specs ───────────────────────────────────────────────────────────
#
# Each command names its implementation as "module:function" inside the
# monarch_mcp_server package plus the argparse flags that map onto the
# function's kwargs. "month" in `window` enables the --month convenience
# (expands to start_date/end_date); "required" marks fns that demand dates.


@dataclass
class Arg:
    flag: str
    dest: str = ""            # function kwarg; "" = handled separately
    kind: str = "str"         # str | int | choice | multi | bool | month
    choices: Optional[list] = None
    help: str = ""
    required: bool = False


@dataclass
class Cmd:
    name: str
    help: str
    fn: str
    args: list = field(default_factory=list)
    window: str = ""          # "" | "optional" | "required-start" | "required-both"


def A(flag: str, dest: str = "", kind: str = "str", **kw: Any) -> Arg:
    return Arg(flag=flag, dest=dest or flag.lstrip("-").replace("-", "_"),
               kind=kind, **kw)


D = "start date YYYY-MM-DD"
U = "end date YYYY-MM-DD"
M = "whole month as YYYY-MM-DD (expands to --since/--until)"

COMMANDS = [
    Cmd("net-worth", "net worth history: daily snapshots + current/earliest/change/high/low",
        "tools.financial:get_net_worth",
        [A("--account-type", help="filter by account type, e.g. brokerage, depository, credit")],
        window="optional"),
    Cmd("net-worth-by-type", "net worth broken down by account type over time",
        "tools.financial:get_net_worth_by_account_type",
        [A("--timeframe", kind="choice", choices=["month", "year"], help="granularity (default month)")],
        window="required-start"),
    Cmd("cashflow", "income vs spending analysis for a period",
        "tools.financial:get_cashflow", [], window="optional"),
    Cmd("cashflow-by-month", "spending trends over time, by category and month",
        "tools.categories:get_cashflow_by_month", [], window="required-both"),
    Cmd("spending-summary", "spending by category, category group, and merchant for a period",
        "tools.summaries:get_spending_summary", [], window="optional"),
    Cmd("transactions-summary", "quick transaction-activity statistics, no filters",
        "tools.summaries:get_transactions_summary", []),
    Cmd("transactions", "list transactions (envelope: count/total_count/truncated — paginate with --offset)",
        "tools.transactions:get_transactions",
        [A("--limit", kind="int", help="page size (default 100)"),
         A("--offset", kind="int", help="skip N rows"),
         A("--account", "account_id", help="single account id"),
         A("--search", help="text match on merchant/description"),
         A("--category", "category_ids", kind="multi", help="category id(s)"),
         A("--category-group", "category_group_ids", kind="multi", help="category group id(s)"),
         A("--account-ids", "account_ids", kind="multi", help="account id(s)"),
         A("--tag", "tag_ids", kind="multi", help="tag id(s)"),
         A("--has-notes", "has_notes", kind="bool", help="only (or --no-…) transactions with notes"),
         A("--is-split", "is_split", kind="bool"),
         A("--is-recurring", "is_recurring", kind="bool"),
         A("--wide-search", "wide_search", kind="bool", help="search beyond the default scan window"),
         A("--scan-limit", "search_scan_limit", kind="int", help="rows scanned for --search (default 200)")],
        window="optional"),
    Cmd("search", "the flexible transaction filter engine (all Monarch filters available)",
        "tools.transactions:search_transactions",
        [A("--search", help="text to match in descriptions/merchants", required=True),
         A("--limit", kind="int"), A("--offset", kind="int"),
         A("--category", "category_ids", kind="multi", help="category id(s)"),
         A("--account-ids", "account_ids", kind="multi", help="account id(s)"),
         A("--tag", "tag_ids", kind="multi", help="tag id(s)"),
         A("--has-attachments", "has_attachments", kind="bool"),
         A("--has-notes", "has_notes", kind="bool"),
         A("--hidden-from-reports", "hidden_from_reports", kind="bool"),
         A("--is-split", "is_split", kind="bool"),
         A("--is-recurring", "is_recurring", kind="bool")],
        window="optional"),
    Cmd("transaction", "full details of one transaction (attachments, splits, tags)",
        "tools.transactions:get_transaction_details",
        [A("--id", "transaction_id", help="transaction id", required=True)]),
    Cmd("needing-review", "transactions flagged for review (envelope: whole-account counts)",
        "tools.transactions:get_transactions_needing_review",
        [A("--days", kind="int", help="look back N days instead of everything"),
         A("--uncategorized-only", "uncategorized_only", kind="bool"),
         A("--without-notes-only", "without_notes_only", kind="bool"),
         A("--limit", kind="int"), A("--offset", kind="int"),
         A("--account", "account_id", help="single account id")]),
    Cmd("recurring", "upcoming recurring transactions (defaults to current month)",
        "tools.transactions:get_recurring_transactions", [], window="optional"),
    Cmd("accounts", "all accounts with balances + per-institution sync state (ok/needs_reauth/…)",
        "tools.accounts:get_accounts", []),
    Cmd("holdings", "investment holdings of one account",
        "tools.accounts:get_account_holdings",
        [A("--account", "account_id", help="investment account id", required=True)]),
    Cmd("balance-history", "full balance history of one account",
        "tools.accounts:get_account_balance_history",
        [A("--account", "account_id", help="account id", required=True)]),
    Cmd("sync-health", "institution connection health — broken links fail silently in Monarch; check this",
        "tools.sync_health:get_account_sync_health",
        [A("--stale-after-days", kind="int", help="flag syncs older than N days (default 3)")]),
    Cmd("budgets", "budget data for a period (defaults to current month)",
        "tools.budgets:get_budgets", [], window="optional"),
    Cmd("categories", "all transaction categories (ids usable for --category filters)",
        "tools.categories:get_transaction_categories", []),
    Cmd("category-groups", "category parent groups",
        "tools.categories:get_transaction_category_groups", []),
    Cmd("category", "one category's details incl. budget amounts for a month",
        "tools.categories:get_category_details",
        [A("--id", "category_id", help="category id", required=True),
         A("--month", help="budget month as YYYY-MM (default: current)")]),
    Cmd("tags", "all transaction tags",
        "tools.tags:get_transaction_tags", []),
    Cmd("rules", "auto-categorization rules with conditions and actions",
        "tools.rules:get_transaction_rules", []),
    Cmd("goals", "savings and debt-paydown goals (ids for goal-contributions)",
        "tools.goals:get_goals", []),
    Cmd("goal-contributions", "a goal's budgeted contributions broken down by funding account",
        "tools.goals:get_goal_contributions",
        [A("--goal", "goal_id", help="goal id", required=True),
         A("--month", help="contribution month as YYYY-MM (default: current)")]),
    Cmd("merchant", "one merchant's details",
        "tools.merchants:get_merchant",
        [A("--id", "merchant_id", help="merchant id", required=True)]),
    Cmd("debt-paydown", "debt paydown plan: APRs, planned payments, projected interest + debt-free date",
        "tools.debt:get_debt_paydown",
        [A("--method", help="plan method (default: planned)")]),
    Cmd("whoami", "who is signed in + what the plan tier entitles (some schema is plan-gated)",
        "tools.identity:monarch_whoami", []),
    Cmd("auth-status", "stored-session diagnostics (auth mode, expiry hints) — no API call",
        "tools.auth:check_auth_status", []),
]


# ── machinery ───────────────────────────────────────────────────────────────

def month_bounds(month: str) -> tuple[str, str]:
    year, mon = month.split("-")
    y, m = int(year), int(mon)
    last = calendar.monthrange(y, m)[1]
    return f"{y:04d}-{m:02d}-01", f"{y:04d}-{m:02d}-{last:02d}"


def add_window(p: argparse.ArgumentParser, which: str) -> None:
    if which == "optional":
        p.add_argument("--since", help=D)
        p.add_argument("--until", help=U)
        p.add_argument("--month", help=M)
    elif which == "required-start":
        p.add_argument("--since", help=D, required=True)
        p.add_argument("--until", help=U)
    elif which == "required-both":
        p.add_argument("--since", help=D, required=True)
        p.add_argument("--until", help=U, required=True)


def window_kwargs(args: argparse.Namespace, which: str) -> dict[str, str]:
    if which == "optional" and getattr(args, "month", None):
        if args.since or args.until:
            raise SystemExit("error: --month cannot be combined with --since/--until")
        since, until = month_bounds(args.month)
        return {"start_date": since, "end_date": until}
    out: dict[str, str] = {}
    if getattr(args, "since", None):
        out["start_date"] = args.since
    if getattr(args, "until", None):
        out["end_date"] = args.until
    return out


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="monarch",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        description="Read-only Monarch Money CLI. Every subcommand is a direct "
                    "call into ~/Code/monarch-mcp-server (no MCP server); output "
                    "is the tool's JSON envelope on stdout.",
        epilog="output shape: list tools return {tool, args, count, total_count, "
               "truncated, data: [...]}; scalars return domain JSON — use "
               'obj.get("data", obj). error:true → stderr + exit 1.\n'
               "auth: 401s mean the cookie died — see `monarch auth-status`, then "
               "the login_setup.py cookie refresh (skill: glen/monarch).")
    sub = parser.add_subparsers(dest="command", metavar="<command>")
    sub.required = True
    for cmd in COMMANDS:
        p = sub.add_parser(cmd.name, help=cmd.help, description=cmd.help,
                           formatter_class=argparse.RawDescriptionHelpFormatter)
        add_window(p, cmd.window)
        for a in cmd.args:
            if a.kind == "int":
                p.add_argument(a.flag, dest=a.dest, type=int, help=a.help, required=a.required)
            elif a.kind == "choice":
                p.add_argument(a.flag, dest=a.dest, choices=a.choices, help=a.help, required=a.required)
            elif a.kind == "multi":
                p.add_argument(a.flag, dest=a.dest, nargs="+", help=a.help, required=a.required)
            elif a.kind == "bool":
                p.add_argument(a.flag, dest=a.dest, action=argparse.BooleanOptionalAction,
                               default=None, help=a.help, required=a.required)
            else:
                p.add_argument(a.flag, dest=a.dest, help=a.help, required=a.required)
    return parser


def resolve(fn_path: str) -> Callable[..., Any]:
    module, func = fn_path.split(":")
    mod = importlib.import_module(f"monarch_mcp_server.{module}")
    return getattr(mod, func)


def main(argv: list[str]) -> int:
    # The engine logs ~30 INFO lines at import (read-only registrations, session
    # restore). stdout must stay clean JSON; keep only real errors on stderr.
    logging.getLogger("monarch_mcp_server").setLevel(logging.ERROR)
    parser = build_parser()
    args = parser.parse_args(argv)
    cmd = next(c for c in COMMANDS if c.name == args.command)

    try:
        fn = resolve(cmd.fn)
    except Exception as e:  # wrong venv / clone moved — loud, actionable
        print(f"error: cannot import {cmd.fn} from monarch_mcp_server: {e}\n"
              f"hint: run via the vendored launcher "
              f"~/.agents/skills/monarch/scripts/monarch (uv --project "
              f"/home/crussell/Code/monarch-mcp-server), not bare python.",
              file=sys.stderr)
        return 3

    kwargs = window_kwargs(args, cmd.window)
    for a in cmd.args:
        val = getattr(args, a.dest, None)
        if val is not None:
            kwargs[a.dest] = val
    kwargs = {k: v for k, v in kwargs.items() if v is not None}

    try:
        raw = asyncio.run(fn(**kwargs))
    except Exception as e:
        print(f"error: {cmd.fn} raised: {e}", file=sys.stderr)
        return 2

    try:
        obj = json.loads(raw) if isinstance(raw, str) else raw
    except json.JSONDecodeError:
        print(raw)  # not JSON — show it raw
        return 0

    if isinstance(obj, dict) and obj.get("error"):
        print(json.dumps(obj, indent=2, default=str), file=sys.stderr)
        return 1
    print(json.dumps(obj, indent=2, default=str))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
