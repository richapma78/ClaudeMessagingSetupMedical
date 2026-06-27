#!/usr/bin/env python3
"""
stopwatch.py - A minute-resolution stopwatch you drive from the command line.

Three verbs, the way a physical stopwatch works:

    python stopwatch.py start            # begin timing
    python stopwatch.py elapsed          # how long since start (running total)
    python stopwatch.py stop             # stop, and report the final total

RESOLUTION IS MINUTES, BY DESIGN. Elapsed time is reported in whole minutes;
seconds are intentionally floored away and never shown. A stopwatch read at
90 seconds reports 1m, at 59 seconds it reports 0m. This is deliberate per the
tool's contract - do not reach for second-level precision here.

Because each command is a separate process, the running clock is kept in a small
JSON state file between invocations (so `start` in one shell and `elapsed` in
another see the same watch). Default location:

    $STOPWATCH_FILE, else ~/.claude_stopwatch.json   (override with --file)

You can run several independent watches by naming them:

    python stopwatch.py start    --name build
    python stopwatch.py start    --name review
    python stopwatch.py elapsed  --name build
    python stopwatch.py stop     --name review

Verbs:
    start     start (or, with --restart, restart) a watch
    elapsed   print the running total without stopping the watch
    stop      stop the watch and print the final total (idempotent once stopped;
              also accepted as 'end')
    reset     forget a watch (or --all of them)

Common options:
    --name NAME   which watch to act on (default: "default")
    --file PATH   state file to use (default: $STOPWATCH_FILE or ~/.claude_stopwatch.json)
    --json        print a machine-readable result line instead of prose
    --quiet       suppress normal output (errors still print)

Help:
    -h, --help, /?, --?, /help, -?    show this help and exit

Exit codes: 0 = ok, 1 = no such / bad watch state, 2 = bad arguments.

Stdlib only - no third-party dependencies (same rule as agent_db.py / delay.py).
"""

import os
import sys
import json
import time
import argparse
from pathlib import Path
from datetime import datetime

DEFAULT_FILE = Path.home() / ".claude_stopwatch.json"
SECONDS_PER_MINUTE = 60


def state_path(args) -> Path:
    """Resolve the state file: --file, then $STOPWATCH_FILE, then the default."""
    return Path(args.file or os.environ.get("STOPWATCH_FILE") or DEFAULT_FILE)


def load_state(path: Path) -> dict:
    """Read the watches dict. A missing or unreadable file means 'no watches yet'."""
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return {}
    except (json.JSONDecodeError, OSError):
        # A corrupt state file shouldn't wedge the tool; start fresh.
        return {}


def save_state(path: Path, data: dict):
    """Write the watches dict atomically (temp file + replace) so a crash mid-write
    can't truncate the live state."""
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(json.dumps(data, indent=2), encoding="utf-8")
    os.replace(tmp, path)


def now_pair():
    """Return (epoch_seconds, local_iso_string) for 'now'. Wall clock - not
    monotonic - because a watch must survive across separate processes."""
    t = time.time()
    iso = datetime.fromtimestamp(t).astimezone().isoformat(timespec="seconds")
    return t, iso


def elapsed_minutes(rec: dict, now_epoch: float) -> int:
    """Whole minutes between a watch's start and its end (or now, if running).
    Floored to the minute - seconds are discarded by design - and never negative."""
    end = rec.get("end_epoch")
    if end is None:
        end = now_epoch
    delta = end - rec["start_epoch"]
    if delta < 0:
        delta = 0.0
    return int(delta // SECONDS_PER_MINUTE)


def human_minutes(mins: int) -> str:
    """Render whole minutes as a short string, e.g. 90 -> '1h30m', 0 -> '0m'."""
    if mins <= 0:
        return "0m"
    out, rem = [], mins
    for label, size in (("d", 1440), ("h", 60), ("m", 1)):
        if rem >= size:
            out.append(f"{rem // size}{label}")
            rem %= size
    return "".join(out) or "0m"


def emit(args, prose: str, payload: dict):
    """Print either the JSON payload or the human prose, honoring --quiet."""
    if args.as_json:
        print(json.dumps(payload), flush=True)
    elif not args.quiet:
        print(prose, flush=True)


def cmd_start(args) -> int:
    path = state_path(args)
    data = load_state(path)
    rec = data.get(args.name)
    if rec is not None and rec.get("end_epoch") is None and not args.restart:
        mins = elapsed_minutes(rec, time.time())
        if not args.quiet:
            print(f"[stopwatch] '{args.name}' is already running "
                  f"({human_minutes(mins)} so far). Use --restart to start over.",
                  file=sys.stderr, flush=True)
        return 1

    epoch, iso = now_pair()
    data[args.name] = {"start_epoch": epoch, "start_iso": iso,
                       "end_epoch": None, "end_iso": None}
    save_state(path, data)
    emit(args,
         f"[stopwatch] '{args.name}' started at {iso}.",
         {"event": "stopwatch_start", "name": args.name, "start": iso})
    return 0


def cmd_elapsed(args) -> int:
    path = state_path(args)
    data = load_state(path)
    rec = data.get(args.name)
    if rec is None:
        if not args.quiet:
            print(f"[stopwatch] no watch named '{args.name}'. Run 'start' first.",
                  file=sys.stderr, flush=True)
        return 1

    mins = elapsed_minutes(rec, time.time())
    running = rec.get("end_epoch") is None
    state = "running" if running else "stopped"
    emit(args,
         f"[stopwatch] '{args.name}': {human_minutes(mins)} elapsed ({state}).",
         {"event": "stopwatch_elapsed", "name": args.name,
          "elapsed_minutes": mins, "running": running,
          "start": rec.get("start_iso"), "end": rec.get("end_iso")})
    return 0


def cmd_stop(args) -> int:
    path = state_path(args)
    data = load_state(path)
    rec = data.get(args.name)
    if rec is None:
        if not args.quiet:
            print(f"[stopwatch] no watch named '{args.name}'. Nothing to stop.",
                  file=sys.stderr, flush=True)
        return 1

    if rec.get("end_epoch") is None:
        epoch, iso = now_pair()
        rec["end_epoch"], rec["end_iso"] = epoch, iso
        save_state(path, data)
        note = ""
    else:
        # Already stopped: report the recorded total, idempotently.
        note = " (already stopped)"

    mins = elapsed_minutes(rec, time.time())
    emit(args,
         f"[stopwatch] '{args.name}' stopped{note}: {human_minutes(mins)} total.",
         {"event": "stopwatch_stop", "name": args.name,
          "elapsed_minutes": mins, "running": False,
          "start": rec.get("start_iso"), "end": rec.get("end_iso")})
    return 0


def cmd_reset(args) -> int:
    path = state_path(args)
    data = load_state(path)
    if args.all:
        data = {}
        save_state(path, data)
        emit(args, "[stopwatch] all watches reset.",
             {"event": "stopwatch_reset", "name": None, "all": True})
        return 0
    if args.name not in data:
        if not args.quiet:
            print(f"[stopwatch] no watch named '{args.name}' to reset.",
                  file=sys.stderr, flush=True)
        return 1
    del data[args.name]
    save_state(path, data)
    emit(args, f"[stopwatch] '{args.name}' reset.",
         {"event": "stopwatch_reset", "name": args.name, "all": False})
    return 0


# Extra help tokens beyond argparse's built-in -h/--help, so the tool answers to
# whatever a user reaches for (matches the .ps1 launchers' help switches).
HELP_TOKENS = {"/?", "--?", "/help", "-?"}


def build_parser():
    ap = argparse.ArgumentParser(
        description=(__doc__ or "").strip(),
        formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="command", required=True)

    def common(p):
        p.add_argument("--name", default="default",
                       help="which watch to act on (default: 'default')")
        p.add_argument("--file", help="state file (default: $STOPWATCH_FILE or "
                                       "~/.claude_stopwatch.json)")
        p.add_argument("--json", action="store_true", dest="as_json",
                       help="print a machine-readable result line")
        p.add_argument("--quiet", action="store_true", help="suppress normal output")

    p_start = sub.add_parser("start", help="start (or --restart) a watch")
    common(p_start)
    p_start.add_argument("--restart", action="store_true",
                         help="restart even if the watch is already running")
    p_start.set_defaults(func=cmd_start)

    p_elapsed = sub.add_parser("elapsed", help="print the running total (minutes)")
    common(p_elapsed)
    p_elapsed.set_defaults(func=cmd_elapsed)

    p_stop = sub.add_parser("stop", aliases=["end"],
                            help="stop the watch and print the total")
    common(p_stop)
    p_stop.set_defaults(func=cmd_stop)

    p_reset = sub.add_parser("reset", help="forget a watch (or --all)")
    common(p_reset)
    p_reset.add_argument("--all", action="store_true", help="reset every watch")
    p_reset.set_defaults(func=cmd_reset)

    return ap


def main(argv=None) -> int:
    argv = list(sys.argv[1:] if argv is None else argv)
    parser = build_parser()
    # Catch the alternate help tokens before argparse rejects them as bad args.
    if any(a in HELP_TOKENS for a in argv):
        parser.print_help()
        return 0
    args = parser.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
