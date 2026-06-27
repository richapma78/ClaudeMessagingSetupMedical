#!/usr/bin/env python3
"""
delay.py - Artificial pause that costs no AI tokens.

The whole point: the wait happens in a plain OS process. No model inference runs
while it sleeps, so a pause spends zero tokens. There are two ways to use it:

  1. AUTOMATIC RETURN (the script finishing IS the signal)
     Run it in the FOREGROUND and the caller simply blocks until it exits:
         python delay.py 30s
     In Claude Code, a foreground command means Claude is idle (no tokens) for the
     whole pause and resumes the moment delay.py returns. Run it in the BACKGROUND
     instead and the harness re-invokes Claude when the process exits - same idea,
     the exit is the wake-up.

  2. RAISE AN EVENT ON COMPLETION (fire something when the timer ends)
     Attach one or more completion hooks; they run only if the delay finishes
     normally (not on Ctrl+C):
         python delay.py 5m --post "build window elapsed" --agent worker_a
         python delay.py 90s --run "python shared/agent_db.py post --agent delay --content done"
         python delay.py 1h --touch state/woke.flag
     --post drops a message on the shared coordination queue (agent_db.py), so
     another Claude window picks it up via /process-queue. --run executes any
     command. --touch writes a signal file something else can watch for.

Duration accepts plain seconds or unit strings, combinable:
     45        ->  45 seconds          2m        ->  120 seconds
     500ms     ->  0.5 seconds         1h30m     ->  5400 seconds
     2.5m      ->  150 seconds         1h2m3s    ->  3723 seconds

Other options:
     --jitter <dur>   add a random 0..jitter on top (humanize the pause)
     --progress <dur> print remaining time every <dur> while waiting
     --quiet          suppress normal output (errors still print)
     --json           print a machine-readable result line at the end
     --message <txt>  include a note in the output / json

Help:
     -h, --help, /?, --?, /help, -?    show this help and exit

Exit codes: 0 = completed, 130 = interrupted (Ctrl+C), 2 = bad arguments.

Stdlib only - no third-party dependencies (same rule as agent_db.py).
"""

import os
import sys
import json
import time
import random
import argparse
import subprocess
from pathlib import Path
from datetime import datetime

_UNITS = {"ms": 0.001, "s": 1, "m": 60, "h": 3600, "d": 86400}

# Extra help tokens beyond argparse's built-in -h/--help, so the tool answers to
# whatever a user reaches for (matches the .ps1 launchers' help switches).
HELP_TOKENS = {"/?", "--?", "/help", "-?"}


def parse_duration(text: str) -> float:
    """Parse '90', '500ms', '2.5m', '1h30m', '1h2m3s' -> seconds (float).

    A bare number is treated as seconds. Unit tokens (ms/s/m/h/d) may be combined.
    """
    s = text.strip().lower()
    if not s:
        raise ValueError("empty duration")

    # Bare number -> seconds.
    try:
        return float(s)
    except ValueError:
        pass

    total = 0.0
    num = ""
    i = 0
    matched = False
    while i < len(s):
        ch = s[i]
        if ch.isdigit() or ch == ".":
            num += ch
            i += 1
            continue
        # Read a unit (longest first so 'ms' wins over 'm').
        unit = None
        for u in ("ms", "s", "m", "h", "d"):
            if s.startswith(u, i):
                unit = u
                break
        if unit is None or num == "":
            raise ValueError(f"can't parse duration near '{s[i:]}' in '{text}'")
        total += float(num) * _UNITS[unit]
        num = ""
        i += len(unit)
        matched = True
    if num != "":
        raise ValueError(f"number '{num}' with no unit in '{text}'")
    if not matched:
        raise ValueError(f"unrecognized duration '{text}'")
    return total


def human(seconds: float) -> str:
    """Render seconds as a short human string, e.g. 5400 -> '1h30m'."""
    if seconds < 1:
        return f"{seconds * 1000:.0f}ms"
    out, rem = [], int(round(seconds))
    for label, size in (("d", 86400), ("h", 3600), ("m", 60), ("s", 1)):
        if rem >= size:
            out.append(f"{rem // size}{label}")
            rem %= size
    return "".join(out) or "0s"


def sleep_with_progress(total: float, progress: float, quiet: bool):
    """Sleep `total` seconds. If progress>0, print remaining every `progress`s.
    Raises KeyboardInterrupt straight through so an interrupt skips the hooks."""
    end = time.monotonic() + total
    next_tick = time.monotonic() + progress if progress > 0 else None
    while True:
        now = time.monotonic()
        remaining = end - now
        if remaining <= 0:
            break
        if next_tick is not None and now >= next_tick:
            if not quiet:
                print(f"[delay] {human(remaining)} remaining", flush=True)
            next_tick += progress
        # Wake up for the next tick (or the end), whichever is sooner.
        step = remaining if next_tick is None else min(remaining, next_tick - now)
        time.sleep(max(0.0, step))


def run_hooks(args, result: dict):
    """Fire the completion hooks. Records what happened into `result`."""
    # 1) Signal file.
    if args.touch:
        p = Path(args.touch)
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(result["finished"] + "\n", encoding="utf-8")
        result["touched"] = str(p)

    # 2) Post to the coordination queue via agent_db.py.
    if args.post is not None:
        db = args.db or os.environ.get("AGENT_DB")
        if not db:
            # Fall back to an agent_db.py sitting next to this script.
            cand = Path(__file__).resolve().parent / "agent_db.py"
            db = str(cand) if cand.exists() else None
        if not db:
            result["post"] = {"ok": False, "error": "no agent_db.py (set --db or $AGENT_DB)"}
        else:
            agent = args.agent or os.environ.get("AGENT_NAME") or "delay"
            cmd = [sys.executable, db, "post", "--agent", agent, "--content", args.post]
            if args.topic:
                cmd += ["--topic", args.topic]
            cp = subprocess.run(cmd, capture_output=True, text=True)
            result["post"] = {"ok": cp.returncode == 0,
                              "agent": agent,
                              "stdout": cp.stdout.strip(),
                              "stderr": cp.stderr.strip()}

    # 3) Arbitrary callback command.
    if args.run:
        cp = subprocess.run(args.run, shell=True)
        result["run"] = {"command": args.run, "returncode": cp.returncode}


def main(argv=None):
    ap = argparse.ArgumentParser(
        description=(__doc__ or "").strip(),
        formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("duration", nargs="?",
                    help="how long to wait: 30, 30s, 5m, 1h30m, 500ms ...")
    ap.add_argument("--for", dest="for_", metavar="DUR",
                    help="alternative to the positional duration")
    ap.add_argument("--jitter", metavar="DUR", default="0",
                    help="add a random 0..JITTER on top of the base duration")
    ap.add_argument("--progress", metavar="DUR", default="0",
                    help="print remaining time every DUR while waiting (0 = never)")
    ap.add_argument("--quiet", action="store_true", help="suppress normal output")
    ap.add_argument("--json", action="store_true", dest="as_json",
                    help="print a machine-readable result line at the end")
    ap.add_argument("--message", help="a note to include in the output/json")

    # Completion hooks ("raise an event when finished").
    ap.add_argument("--touch", metavar="FILE", help="write a signal file on completion")
    ap.add_argument("--run", metavar="CMD", help="run a shell command on completion")
    ap.add_argument("--post", metavar="TEXT",
                    help="post TEXT to the coordination queue (agent_db.py) on completion")
    ap.add_argument("--agent", help="agent name for --post (default: $AGENT_NAME or 'delay')")
    ap.add_argument("--topic", help="topic for --post")
    ap.add_argument("--db", help="path to agent_db.py for --post (default: $AGENT_DB)")

    # Catch the alternate help tokens before argparse rejects them as bad args.
    if any(a in HELP_TOKENS for a in (sys.argv[1:] if argv is None else argv)):
        ap.print_help()
        return 0

    args = ap.parse_args(argv)

    spec = args.duration or args.for_
    if not spec:
        ap.error("a duration is required (positional or --for)")
    try:
        base = parse_duration(spec)
        jitter = parse_duration(args.jitter) if args.jitter else 0.0
        progress = parse_duration(args.progress) if args.progress else 0.0
    except ValueError as e:
        ap.error(str(e))
    if base < 0 or jitter < 0 or progress < 0:
        ap.error("durations must not be negative")

    extra = random.uniform(0, jitter) if jitter > 0 else 0.0
    total = base + extra

    started_mono = time.monotonic()
    result = {
        "event": "delay_complete",
        "requested_seconds": round(total, 3),
        "base_seconds": round(base, 3),
        "jitter_seconds": round(extra, 3),
        "started": datetime.now().astimezone().isoformat(),
    }
    if args.message:
        result["message"] = args.message

    if not args.quiet:
        note = f" ({args.message})" if args.message else ""
        jit = f" (+{human(extra)} jitter)" if extra > 0 else ""
        print(f"[delay] pausing {human(total)}{jit}{note} ...", flush=True)

    try:
        sleep_with_progress(total, progress, args.quiet)
    except KeyboardInterrupt:
        if not args.quiet:
            elapsed = time.monotonic() - started_mono
            print(f"\n[delay] interrupted after {human(elapsed)} - hooks NOT fired.",
                  file=sys.stderr, flush=True)
        return 130

    result["actual_seconds"] = round(time.monotonic() - started_mono, 3)
    result["finished"] = datetime.now().astimezone().isoformat()

    run_hooks(args, result)

    if args.as_json:
        print(json.dumps(result), flush=True)
    elif not args.quiet:
        print(f"[delay] done after {human(result['actual_seconds'])}.", flush=True)

    return 0


if __name__ == "__main__":
    sys.exit(main())
