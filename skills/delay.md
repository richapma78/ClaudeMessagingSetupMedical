---
description: Pause without spending tokens — wait out a build, back off before a retry, or fire a hook when the timer ends
argument-hint: <duration e.g. 30s, 5m, 1h30m> [--post "msg" | --touch FILE | --run CMD]
---

A token-free pause, for any agent. The wait happens in a plain OS process, so
**no model inference runs while it sleeps** — the pause costs zero tokens. Useful
when you need to hold before re-checking the queue, give a teammate time to
respond, let a build/test/CI cycle finish, or back off before retrying a flaky
command.

Run it in the FOREGROUND and you (Claude) simply block until it returns — idle, no
tokens — then resume the instant it exits:
```
python "$(Split-Path $env:AGENT_DB)\delay.py" $ARGUMENTS
```

Duration accepts plain seconds or unit strings, combinable: `45`, `30s`, `5m`,
`500ms`, `1h30m`, `1h2m3s`.

Optionally fire a completion hook when (and only when) the timer finishes
normally — these do NOT fire if the wait is interrupted:

- Drop a message on the shared queue so a teammate picks it up via /process-queue
  (it posts as your agent automatically — `$env:AGENT_NAME`, via the shared
  `agent_db.py` sitting next to the script):
  ```
  python "$(Split-Path $env:AGENT_DB)\delay.py" 5m --post "build window elapsed" --topic integration
  ```
- Write a signal file something else can watch for:
  ```
  python "$(Split-Path $env:AGENT_DB)\delay.py" 90s --touch state\woke.flag
  ```
- Run any command on completion:
  ```
  python "$(Split-Path $env:AGENT_DB)\delay.py" 2m --run "git fetch origin"
  ```

Other flags: `--jitter <dur>` (add a random 0..jitter), `--progress <dur>` (print
remaining time periodically), `--json` (machine-readable result), `--quiet`.

Exit codes: 0 = completed, 130 = interrupted (hooks NOT fired), 2 = bad arguments.
