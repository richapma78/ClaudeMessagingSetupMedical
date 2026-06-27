#!/usr/bin/env python3
"""
agent_db.py — Shared coordination DB for the Claude Code multi-agent setup.

This is the single source of truth all the Claude Code windows talk to:
  - a message queue (discussion + steering, same idea as the API pipeline)
  - a file-lock claim table (prevents the code workers from colliding)

It is invoked two ways:
  1. As a library by the skills (process_queue, etc.)
  2. As a CLI so a Claude Code agent can run it from the shell, e.g.
       python agent_db.py claim   --agent worker_a --paths src/api/*.py
       python agent_db.py release --agent worker_a --all
       python agent_db.py post    --agent designer_1 --content "I propose X"
       python agent_db.py read    --since 0
       python agent_db.py locks

The DB lives at  <root>/state/coord.db  (override with COORD_DB env var).
WAL mode is on, so the four windows can read/write concurrently and SQLite
serializes the writes for us — that's what makes the claim table race-safe.
"""

import os
import sys
import json
import time
import fnmatch
import sqlite3
import argparse
from pathlib import Path
from datetime import datetime, timezone
from contextlib import contextmanager

ROOT    = Path(os.environ.get("PIPELINE_ROOT", Path(__file__).parent)).resolve()
DB_PATH = Path(os.environ.get("COORD_DB", ROOT / "state" / "coord.db"))

# How long a claim is honored before it's considered stale and auto-expired,
# so a crashed agent can't hold a lock forever.
LOCK_TTL_SECONDS = 30 * 60


@contextmanager
def get_conn():
    DB_PATH.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(DB_PATH, timeout=15)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA journal_mode=WAL")
    conn.execute("PRAGMA busy_timeout=10000")
    try:
        yield conn
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def init_db():
    with get_conn() as conn:
        conn.execute("""
            CREATE TABLE IF NOT EXISTS messages (
                id        INTEGER PRIMARY KEY AUTOINCREMENT,
                agent     TEXT NOT NULL,
                role      TEXT NOT NULL DEFAULT 'agent',
                content   TEXT NOT NULL,
                topic     TEXT,
                processed INTEGER NOT NULL DEFAULT 0,
                ts        TEXT NOT NULL
            )
        """)
        # File claims. `pattern` is a glob the owner intends to edit. A row is a
        # live lock until released or until it ages past LOCK_TTL_SECONDS.
        conn.execute("""
            CREATE TABLE IF NOT EXISTS claims (
                id        INTEGER PRIMARY KEY AUTOINCREMENT,
                agent     TEXT NOT NULL,
                pattern   TEXT NOT NULL,
                ts        TEXT NOT NULL,
                epoch     INTEGER NOT NULL
            )
        """)
        # Per-agent read state. The `processed` column above is a single global
        # flag, which is wrong when messages have multiple addressees: one agent
        # marking an all-hands message would hide it from everyone else. Instead we
        # track read state per (agent, message): a message is "unprocessed for me"
        # until I have a row here. `processed` is kept only for backward compat and
        # is no longer used to decide what an agent still needs to see.
        conn.execute("""
            CREATE TABLE IF NOT EXISTS reads (
                agent      TEXT NOT NULL,
                message_id INTEGER NOT NULL,
                ts         TEXT NOT NULL,
                PRIMARY KEY (agent, message_id)
            )
        """)
        conn.execute("CREATE INDEX IF NOT EXISTS idx_msg_proc ON messages(processed)")
        conn.execute("CREATE INDEX IF NOT EXISTS idx_claim_agent ON claims(agent)")
        conn.execute("CREATE INDEX IF NOT EXISTS idx_reads_agent ON reads(agent)")


# ── claim expiry ──────────────────────────────────────────────────────────────

def _purge_stale(conn):
    cutoff = int(time.time()) - LOCK_TTL_SECONDS
    conn.execute("DELETE FROM claims WHERE epoch < ?", (cutoff,))


def _patterns_overlap(a: str, b: str) -> bool:
    """Conservative overlap test between two globs. If either matches the other's
    literal-ish form, or they share a directory prefix, treat as overlapping."""
    if a == b:
        return True
    # Strip globs to a directory prefix and compare prefixes.
    def prefix(p):
        out = []
        for part in Path(p).parts:
            if any(ch in part for ch in "*?[]"):
                break
            out.append(part)
        return Path(*out) if out else Path(".")
    pa, pb = prefix(a), prefix(b)
    try:
        pa.relative_to(pb); return True
    except ValueError:
        pass
    try:
        pb.relative_to(pa); return True
    except ValueError:
        pass
    # Also catch direct glob matches (e.g. 'src/*.py' vs 'src/api.py')
    return fnmatch.fnmatch(b, a) or fnmatch.fnmatch(a, b)


# ── claims API ────────────────────────────────────────────────────────────────

def claim(agent: str, patterns: list[str]) -> dict:
    """Try to claim one or more path globs. Atomic: either all granted or none.
    Returns {ok, granted|conflicts}."""
    with get_conn() as conn:
        _purge_stale(conn)
        held = conn.execute("SELECT agent, pattern FROM claims").fetchall()
        conflicts = []
        for want in patterns:
            for row in held:
                if row["agent"] != agent and _patterns_overlap(row["pattern"], want):
                    conflicts.append({"pattern": want,
                                      "held_by": row["agent"],
                                      "their_pattern": row["pattern"]})
        if conflicts:
            return {"ok": False, "conflicts": conflicts}
        epoch = int(time.time())
        for want in patterns:
            conn.execute(
                "INSERT INTO claims(agent,pattern,ts,epoch) VALUES(?,?,?,?)",
                (agent, want, now(), epoch))
        return {"ok": True, "granted": patterns}


def release(agent: str, patterns: list[str] | None = None, all_: bool = False) -> dict:
    with get_conn() as conn:
        if all_:
            conn.execute("DELETE FROM claims WHERE agent=?", (agent,))
            return {"ok": True, "released": "all"}
        released = []
        for p in (patterns or []):
            cur = conn.execute("DELETE FROM claims WHERE agent=? AND pattern=?", (agent, p))
            if cur.rowcount:
                released.append(p)
        return {"ok": True, "released": released}


def list_locks() -> list[dict]:
    with get_conn() as conn:
        _purge_stale(conn)
        rows = conn.execute("SELECT agent,pattern,ts FROM claims ORDER BY agent").fetchall()
    return [dict(r) for r in rows]


def _file_covered(file_path: str, pattern: str) -> bool:
    """Is a single committed file covered by one of an agent's claim patterns?
    Handles directory prefixes ('src/api/' or 'src/api'), globs ('src/api/*.py'),
    and exact files ('src/db/handlers.py'). Separator-agnostic."""
    f = file_path.replace("\\", "/").strip().lstrip("./")
    p = pattern.replace("\\", "/").strip().lstrip("./")
    if not f or not p:
        return False
    if p.endswith("/"):                       # explicit directory claim
        return f == p.rstrip("/") or f.startswith(p)
    if any(ch in p for ch in "*?["):          # glob claim
        return fnmatch.fnmatch(f, p)
    return f == p or f.startswith(p + "/")     # plain path: file or dir prefix


def files_unclaimed(agent: str, paths: list[str]) -> list[str]:
    """Return the subset of `paths` NOT covered by any live claim held by `agent`."""
    with get_conn() as conn:
        _purge_stale(conn)
        rows = conn.execute("SELECT pattern FROM claims WHERE agent=?", (agent,)).fetchall()
    patterns = [r["pattern"] for r in rows]
    return [f for f in paths if not any(_file_covered(f, pat) for pat in patterns)]


# ── queue API ─────────────────────────────────────────────────────────────────

def post(agent: str, content: str, topic: str = None, role: str = "agent") -> int:
    with get_conn() as conn:
        cur = conn.execute(
            "INSERT INTO messages(agent,role,content,topic,ts) VALUES(?,?,?,?,?)",
            (agent, role, content, topic, now()))
        return cur.lastrowid


def read(since_id: int = 0, unprocessed_only: bool = False,
         exclude_agent: str = None, reader: str = None) -> list[dict]:
    """Return queue messages with id > since_id, oldest first.

    unprocessed_only -> only rows this READER has not yet marked read. Read state
                        is per-agent (the `reads` table), so an all-hands message
                        stays unprocessed for each agent until that agent marks it
                        itself. Requires `reader`.
    reader           -> the agent asking; whose per-agent read state to filter by.
    exclude_agent    -> omit rows authored by this agent (pass your own name to
                        hide your own posts so you only see the rest of the crew).
    """
    if unprocessed_only and not reader:
        raise ValueError("unprocessed_only requires a reader (whose read state to check)")
    clauses, params = ["id>?"], [since_id]
    if unprocessed_only:
        clauses.append("id NOT IN (SELECT message_id FROM reads WHERE agent=?)")
        params.append(reader)
    if exclude_agent:
        clauses.append("agent<>?")
        params.append(exclude_agent)
    sql = "SELECT * FROM messages WHERE " + " AND ".join(clauses) + " ORDER BY id"
    with get_conn() as conn:
        rows = conn.execute(sql, params).fetchall()
    return [dict(r) for r in rows]


def mark_read(agent: str, ids: list[int]):
    """Record that `agent` has processed these message ids. Per-agent: marking a
    message read for one agent does not hide it from the others."""
    with get_conn() as conn:
        conn.executemany(
            "INSERT OR IGNORE INTO reads(agent, message_id, ts) VALUES(?,?,?)",
            [(agent, i, now()) for i in ids])


# ── CLI ───────────────────────────────────────────────────────────────────────

def _print(obj):
    print(json.dumps(obj, indent=2))


def main():
    init_db()
    ap = argparse.ArgumentParser(description="Coordination DB CLI for Claude Code agents")
    sub = ap.add_subparsers(dest="cmd", required=True)

    c = sub.add_parser("claim"); c.add_argument("--agent", required=True)
    c.add_argument("--paths", required=True, nargs="+", help="path globs to claim")

    r = sub.add_parser("release"); r.add_argument("--agent", required=True)
    r.add_argument("--paths", nargs="*"); r.add_argument("--all", action="store_true")

    sub.add_parser("locks")

    p = sub.add_parser("post"); p.add_argument("--agent", required=True)
    p.add_argument("--content", help="message body; omit and pass --stdin for long/multi-line text")
    p.add_argument("--stdin", action="store_true",
                   help="read the message body from stdin (avoids all shell-quoting of prose)")
    p.add_argument("--topic")
    p.add_argument("--role", default="agent")

    rd = sub.add_parser("read"); rd.add_argument("--since", type=int, default=0)
    rd.add_argument("--unprocessed", action="store_true",
                    help="only messages YOU (--agent) haven't marked read yet; requires --agent")
    rd.add_argument("--agent", metavar="AGENT",
                    help="the reader; whose per-agent read state --unprocessed filters by")
    rd.add_argument("--exclude", metavar="AGENT",
                    help="omit messages authored by AGENT (pass your own name to hide your own posts)")

    mp = sub.add_parser("mark"); mp.add_argument("--agent", required=True,
                    help="the agent marking these read (read state is per-agent)")
    mp.add_argument("--ids", required=True, nargs="+", type=int)

    ck = sub.add_parser("check", help="Exit non-zero if any path isn't claimed by --agent")
    ck.add_argument("--agent", required=True)
    ck.add_argument("--paths", nargs="*", default=[])
    ck.add_argument("--stdin", action="store_true", help="also read newline-separated paths from stdin")

    args = ap.parse_args()

    if args.cmd == "claim":
        _print(claim(args.agent, args.paths))
    elif args.cmd == "release":
        _print(release(args.agent, args.paths, all_=args.all))
    elif args.cmd == "locks":
        _print(list_locks())
    elif args.cmd == "post":
        if args.stdin:
            content = sys.stdin.read()
        elif args.content is not None:
            content = args.content
        else:
            ap.error("post requires --content TEXT or --stdin")
        _print({"ok": True, "id": post(args.agent, content, args.topic, args.role)})
    elif args.cmd == "read":
        if args.unprocessed and not args.agent:
            ap.error("read --unprocessed requires --agent (read state is per-agent)")
        _print(read(args.since, unprocessed_only=args.unprocessed,
                    exclude_agent=args.exclude, reader=args.agent))
    elif args.cmd == "mark":
        mark_read(args.agent, args.ids); _print({"ok": True, "agent": args.agent, "marked": args.ids})
    elif args.cmd == "check":
        paths = list(args.paths)
        if args.stdin:
            paths += [ln.strip() for ln in sys.stdin.read().splitlines() if ln.strip()]
        unclaimed = files_unclaimed(args.agent, paths)
        if unclaimed:
            print(f"[pre-commit] BLOCKED: these files are not claimed by {args.agent}:")
            for u in unclaimed:
                print(f"    {u}")
            print(f"Claim them first in your Claude Code window:  /claim {' '.join(unclaimed)}")
            print("If they belong to another worker, coordinate via the queue instead of committing.")
            sys.exit(1)
        print(f"[pre-commit] OK: all staged files are claimed by {args.agent}")
        sys.exit(0)


if __name__ == "__main__":
    main()
