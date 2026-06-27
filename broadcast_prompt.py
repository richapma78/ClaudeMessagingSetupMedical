#!/usr/bin/env python3
"""
broadcast_prompt.py - UserPromptSubmit hook that mirrors the human's typed prompt
onto the shared coordination queue so the whole crew can see it.

Claude Code runs this on EVERY prompt submit, piping a JSON object on stdin whose
"prompt" field holds the text the human just typed. We post that text to
agent_db.py as author 'human', tagged with the window it was typed into (the agent
named by $AGENT_NAME). That tag is the point: a reader can tell WHO the human was
speaking to directly, so a message typed at worker_a shows up for the others as
context - "[to worker_a] ..." - and they don't all act on it. Only the addressee
(or an explicit all-hands message) is meant to act.

Design rules:
  * SILENT - writes nothing to stdout, so nothing is injected back into the window.
  * FAIL-OPEN - always exits 0, even on error, so a queue hiccup can never block or
    swallow the prompt you just typed. The prompt still reaches the agent in that
    window normally; this only mirrors a copy to the team.
  * Skips local mechanics, not crew messages: empty input, slash commands ('/...'),
    and shell passthrough lines ('!...').

Stdlib only - same rule as agent_db.py / delay.py.
"""

import os
import sys
import json
import subprocess
from pathlib import Path


def resolve_db():
    """Where to post: $AGENT_DB, else an agent_db.py sitting next to this script."""
    db = os.environ.get("AGENT_DB")
    if db:
        return db
    cand = Path(__file__).resolve().parent / "agent_db.py"
    return str(cand) if cand.exists() else None


def read_prompt():
    """Pull the typed prompt out of the hook's stdin JSON. Tolerant of a leading
    BOM (some shells prepend one when piping). Returns '' on any problem."""
    try:
        raw = sys.stdin.buffer.read().decode("utf-8-sig").strip()
        if not raw:
            return ""
        return (json.loads(raw).get("prompt") or "").strip()
    except Exception:
        return ""


def main() -> int:
    prompt = read_prompt()
    if not prompt:
        return 0
    # Local mechanics, not messages to the crew.
    if prompt.startswith("/") or prompt.startswith("!"):
        return 0

    db = resolve_db()
    if not db:
        return 0  # not running inside the crew - nothing to mirror to

    # Whom the human was speaking to: the agent whose window this is.
    addressee = os.environ.get("AGENT_NAME") or "?"
    content = f"[to {addressee}] {prompt}"

    try:
        subprocess.run(
            [sys.executable, db, "post", "--agent", "human",
             "--content", content, "--topic", f"to:{addressee}"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10)
    except Exception:
        pass  # fail open - a posting error must not affect the live prompt
    return 0


if __name__ == "__main__":
    sys.exit(main())
