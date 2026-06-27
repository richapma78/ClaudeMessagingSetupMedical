#!/usr/bin/env python3
r"""
monitor_queue.py — HUMAN-ONLY live console for the crew's shared queue.

Runs a continuously-updating feed of the message queue AND lets you type messages
straight in: anything you enter is posted to the queue (as author "human", or the
AGENT_NAME env var if set). It's the always-on, manual counterpart to the agents'
/process-queue + /post-message skills — your steering cockpit in one window.

Like inject_message.py, this is NOT copied into the agent clones or shared\: it
lives at the framework root so only you run it.

    python monitor_queue.py
    python monitor_queue.py --tail 40       # show last 40 on start (default 20)
    python monitor_queue.py --interval 0.5  # poll faster (default 1.0s)

Type a line + Enter to post it. End a line with " #topic" to tag a thread, e.g.
    switch to REST #steering
Type /quit (or Ctrl+C, or Ctrl+Z then Enter) to exit. Reads/writes the same DB
the running agents use: <root>\shared\state\coord.db (override with COORD_DB).

Note: new messages may print while you are mid-typing — that's just the live feed
landing on your line; what you've typed is still intact, press Enter to send it.
"""
import os
import sys
import threading
import argparse

HERE = os.path.dirname(os.path.abspath(__file__))
os.environ.setdefault("COORD_DB", os.path.join(HERE, "shared", "state", "coord.db"))

import agent_db  # noqa: E402  (import after COORD_DB is set so DB_PATH resolves right)


def fmt(m):
    topic = f" #{m['topic']}" if m.get("topic") else ""
    ts = (m.get("ts") or "")[11:19]   # HH:MM:SS slice of the ISO timestamp
    return f"[{m['id']:>4}] {ts} {m['agent']}{topic}: {m['content']}"


def main():
    ap = argparse.ArgumentParser(
        description="Human: live queue monitor + inline poster.")
    ap.add_argument("--tail", type=int, default=20,
                    help="how many recent messages to show on start (default 20)")
    ap.add_argument("--interval", type=float, default=1.0,
                    help="seconds between polls for new messages (default 1.0)")
    ap.add_argument("--agent", default=os.environ.get("AGENT_NAME", "human"),
                    help="author name for messages you type (default: human)")
    args = ap.parse_args()

    agent_db.init_db()

    print(f"=== crew queue monitor ===  posting as '{args.agent}'")
    print(f"DB: {agent_db.DB_PATH}")
    print("Type a message + Enter to post.  End with ' #topic' to tag.  /quit to exit.\n")

    # Print the existing tail and remember the high-water id so the feed only
    # shows what arrives from here on.
    history = agent_db.read(0)
    for m in history[-args.tail:]:
        print(fmt(m))
    last_id = history[-1]["id"] if history else 0

    stop = threading.Event()

    def feed():
        nonlocal last_id
        while not stop.is_set():
            try:
                for m in agent_db.read(last_id):
                    print("\n" + fmt(m))
                    last_id = m["id"]
            except Exception:
                pass  # transient DB lock etc. — just retry next poll
            stop.wait(args.interval)

    threading.Thread(target=feed, daemon=True).start()

    try:
        while True:
            line = input().strip()
            if not line:
                continue
            if line.lower() in ("/quit", "/exit", "/q"):
                break
            topic = None
            # A trailing " #topic" (single word) becomes the message's topic tag.
            parts = line.rsplit(" #", 1)
            if len(parts) == 2 and parts[1] and " " not in parts[1]:
                line, topic = parts[0].rstrip(), parts[1]
            mid = agent_db.post(args.agent, line, topic, role="human")
            tag = f" #{topic}" if topic else ""
            print(f"  -> posted #{mid}{tag}")
    except (EOFError, KeyboardInterrupt):
        pass
    finally:
        stop.set()
    print("\nmonitor stopped.")


if __name__ == "__main__":
    main()
