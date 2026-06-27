#!/usr/bin/env python3
r"""
inject_message.py — HUMAN-ONLY: drop a single message onto the crew's shared queue.

This is the manual counterpart to the agents' /post-message skill, meant for you
(the human) to steer the crew from a plain terminal. It posts as author "human"
(role "human") so the crew can tell your steering apart from agent chatter.

It is deliberately NOT copied into the agent clones or into shared\ — it lives at
the framework root so only you can run it. The agents have no equivalent for
injecting as "human", and (by design) no command to reset the queue or locks.

Usage:
    python inject_message.py "Drop GraphQL, go REST"
    python inject_message.py "..." --topic steering
    python inject_message.py --to worker_a "rebase before you push"
    echo "a long, multi-line message" | python inject_message.py --stdin

Writes to the same DB the running agents read: <root>\shared\state\coord.db
(override with the COORD_DB environment variable).
"""
import os
import sys
import argparse

HERE = os.path.dirname(os.path.abspath(__file__))
# Target the DB the launched agents actually use, unless COORD_DB is already set.
# (The launcher points agents at shared\agent_db.py, which resolves its DB to
# shared\state\coord.db — mirror that here.)
os.environ.setdefault("COORD_DB", os.path.join(HERE, "shared", "state", "coord.db"))

import agent_db  # noqa: E402  (import after COORD_DB is set so DB_PATH resolves right)


def main():
    ap = argparse.ArgumentParser(
        description="Human: post a message to the crew's shared queue.")
    ap.add_argument("content", nargs="?",
                    help="message text (omit and use --stdin for long/multi-line text)")
    ap.add_argument("--stdin", action="store_true",
                    help="read the message body from stdin instead of the argument")
    ap.add_argument("--topic", help="optional thread topic to tag the message with")
    ap.add_argument("--to", metavar="AGENT",
                    help="address one agent: prepends [to <AGENT>] and sets topic to:<AGENT>")
    ap.add_argument("--agent", default="human",
                    help="author name to post under (default: human)")
    args = ap.parse_args()

    if args.stdin:
        content = sys.stdin.read().strip()
    elif args.content is not None:
        content = args.content
    else:
        ap.error("give a message as an argument, or pass --stdin")

    if not content:
        ap.error("empty message — nothing to post")

    topic = args.topic
    if args.to:
        content = f"[to {args.to}] {content}"
        if not topic:
            topic = f"to:{args.to}"

    agent_db.init_db()
    mid = agent_db.post(args.agent, content, topic, role="human")
    where = f" (topic {topic})" if topic else ""
    print(f"posted #{mid} as {args.agent}{where}")


if __name__ == "__main__":
    main()
