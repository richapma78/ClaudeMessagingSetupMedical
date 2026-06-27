---
description: Minute-resolution stopwatch — start / elapsed / stop a timer that persists across commands
argument-hint: start | elapsed | stop  [--name NAME]
---

A simple stopwatch for timing your own work, for any agent — how long a build ran,
how long a design discussion has been open, how long a chunk of work took.
**Resolution is minutes by design: seconds are floored away and never shown** (a
watch read at 90 seconds reports 1m).

Three verbs, like a physical stopwatch. The running clock persists between
commands in a small state file, so `start` and a later `elapsed`/`stop` see the
same watch:

```
python "$(Split-Path $env:AGENT_DB)\stopwatch.py" $ARGUMENTS
```

- Begin timing:
  ```
  python "$(Split-Path $env:AGENT_DB)\stopwatch.py" start
  ```
- Check the running total without stopping:
  ```
  python "$(Split-Path $env:AGENT_DB)\stopwatch.py" elapsed
  ```
- Stop and report the final total (idempotent once stopped):
  ```
  python "$(Split-Path $env:AGENT_DB)\stopwatch.py" stop
  ```

Run several independent timers at once by naming them with `--name`:
```
python "$(Split-Path $env:AGENT_DB)\stopwatch.py" start   --name build
python "$(Split-Path $env:AGENT_DB)\stopwatch.py" elapsed --name build
```

Other verbs/flags: `reset [--all]` (forget a watch), `--json`, `--quiet`. State
lives in `$STOPWATCH_FILE` or `~/.claude_stopwatch.json` (override with `--file`).

Exit codes: 0 = ok, 1 = no such / bad watch state, 2 = bad arguments.
