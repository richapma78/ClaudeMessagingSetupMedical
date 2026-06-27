#!/usr/bin/env python3
r"""
clone_jail.py — PreToolUse hook that keeps an agent out of OTHER agents' clones.

Each crew agent runs in its own clone under <root>\agents\<name>\. The sibling
clones at <root>\agents\<other>\ are off-limits: reading another agent's CLAUDE.md
is what makes a confused agent drift into the wrong persona. The persona files say
"don't" — this hook makes it "can't", because PreToolUse hooks still run under
--dangerously-skip-permissions.

What it blocks: any Read / Edit / Write / NotebookEdit / Glob / Grep / LS (and,
best-effort, Bash) whose target path resolves INTO a sibling agent's clone.
Everything else is allowed — the agent's own clone, the shared\ folder, the OS temp
dir, etc. In particular shared\ is always reachable (it sits beside agents\, not
under it), so /delay, /stopwatch and the agent_db CLI keep working.

Identity comes from the window's environment (the launcher sets it, and hooks
inherit it):
  AGENT_NAME — this agent's name
  AGENT_DB   — <root>\shared\agent_db.py, from which we derive <root>\agents\

Fail-open: if AGENT_NAME/AGENT_DB are unset (a human running by hand), or the hook
input can't be understood, or anything unexpected happens, the call is ALLOWED —
the same philosophy as the framework's other hooks. The hook only ever BLOCKS a
clear cross-clone access; it never blocks on its own errors.

Hook contract: reads the PreToolUse JSON on stdin. To block, it exits 2 with a
reason on stderr (Claude Code feeds that back to the model). To allow, it exits 0.

Best-effort Bash note: for Bash it inspects only path-like tokens (those that
contain a \ or / separator). A bare agent NAME mentioned in a message body has no
separator, so posting about other agents is never blocked. Bash remains the one
place an agent could still wriggle out (e.g. a cleverly built path); the structured
file tools above are the reliable enforcement.
"""
import os
import re
import sys
import json
from pathlib import Path


def _allow():
    sys.exit(0)


def _deny(reason):
    sys.stderr.write(reason)
    sys.exit(2)


def main():
    agent = os.environ.get("AGENT_NAME")
    agent_db = os.environ.get("AGENT_DB")
    if not agent or not agent_db:
        _allow()  # manual/human use — don't jail

    try:
        shared_dir = Path(agent_db).resolve().parent     # <root>\shared
        root = shared_dir.parent                          # <root>
        agents_dir = (root / "agents").resolve()          # <root>\agents
        own_clone = (agents_dir / agent).resolve()        # <root>\agents\<me>
    except Exception:
        _allow()

    try:
        data = json.load(sys.stdin)
    except Exception:
        _allow()

    tool = data.get("tool_name", "")
    tin = data.get("tool_input") or {}
    cwd = data.get("cwd") or os.getcwd()

    def offending(path_str):
        """Return the resolved path if it lands in a SIBLING clone, else None."""
        if not path_str:
            return None
        try:
            p = Path(path_str)
            if not p.is_absolute():
                p = Path(cwd) / p
            p = p.resolve()
            # inside agents\ but not inside my own clone == another agent's clone
            inside_agents = (agents_dir == p) or (agents_dir in p.parents)
            inside_mine = (own_clone == p) or (own_clone in p.parents)
        except Exception:
            return None
        return p if (inside_agents and not inside_mine) else None

    # Candidate paths from the structured file tools.
    candidates = []
    for key in ("file_path", "notebook_path", "path"):
        v = tin.get(key)
        if isinstance(v, str):
            candidates.append(v)

    # Best-effort for Bash: only tokens that look like paths (contain a separator).
    if tool == "Bash":
        cmd = tin.get("command", "")
        if isinstance(cmd, str):
            candidates += re.findall(r"[^\s'\"]*[\\/][^\s'\"]*", cmd)

    for c in candidates:
        hit = offending(c)
        if hit:
            _deny(
                f"[clone-jail] BLOCKED: '{c}' resolves into another agent's clone "
                f"({hit}). You are {agent}; you may only touch your own clone and "
                f"the shared folder — never another agent's folder, including "
                f"their CLAUDE.md. If you need something from another agent, ask on "
                f"the queue with /post-message instead."
            )

    _allow()


if __name__ == "__main__":
    main()
