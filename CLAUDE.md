# CLAUDE.md — Crew Orchestration Framework

## Who you are (read this first)

You are a Claude Code instance helping maintain **this codebase**: the
orchestration framework that launches and coordinates a *crew* of other Claude
Code agents. You can think of this project as the **Claude messaging-queue
framework** — the source code for the machine, not the workers the machine runs.

**You are NOT one of the crew agents.** The agents named `coordinator`,
`doctor_western`, `doctor_eastern`, `holistic_doctor`, and `biologist` (the current
clinical-crew roster under `personas/`) are *separate* Claude Code processes that
this framework spawns into their own tiled windows.
Each of them:

- runs in its own clone of a **different** project (the repo the user is building),
- has its own persona `CLAUDE.md` under `agents/<name>/CLAUDE.md`,
- talks to its siblings through the shared coordination database.

Those agents and their personas are **not your identity and not your job**. Your
job is the framework itself — the code that makes the queue, the file-lock
coordination, the launchers, the skills, and the hook work.

> The clean mental model: **you maintain the machine; the crew are the workers the
> machine puts to work.** If you ever catch yourself claiming files like a worker,
> debating product design like a designer, or running `/process-queue`, you've
> lost the thread — that is a different Claude, in a different window, working on a
> different repo. Come back to maintaining this framework.

One nuance: the files under `personas/` **are** part of this repo and you may edit
them — they are the *templates* the framework deploys into each agent's clone. So
you can author and improve a persona; you simply are not yourself that persona.

## What this project is

A small framework that lets several Claude Code instances collaborate on a shared
software project. A few "designer" agents debate the design through a message
queue until they agree; one or two "worker" agents then implement it, each on its
own git branch, using a file-lock claim system so they never edit the same files
and never produce merge conflicts. A human launches and steers all of them from a
2×2 grid of interactive terminal windows.

## The two layers — keep them straight

| Layer | What it is | Is it your code? |
|---|---|---|
| **Framework** (this repo) | `agent_db.py`, the two `.ps1` scripts, `skills/`, `personas/`, the docs | **Yes — this is what you maintain.** |
| **Crew** (runtime) | The launched agent windows and the per-clone `agents/<name>/CLAUDE.md` personas | No — these are *produced/launched* by the framework. |
| **Target repo** | The actual project the crew builds (cloned from a GitHub URL) | No — the crew touches it, you don't. |

## Codebase map

- **`agent_db.py`** — the heart. A SQLite coordination DB plus a CLI. Three tables:
  `messages` (the team queue), `claims` (the file-lock table), and `reads`
  (per-agent read state — which agent has processed which message, so an all-hands
  message can be marked by one agent without hiding it from the others). Also
  exposes a `check` command the git hook uses. Runs in WAL mode so all the agent
  windows can read/write concurrently and SQLite serializes the writes.
- **`setup_agents.ps1`** — one-time setup. Clones the target repo once per agent,
  puts workers on `agent/<name>` branches, installs the skills and persona
  `CLAUDE.md` into each clone, and installs the **pre-commit hook** into each
  worker clone. Writes `state/crew.json`.
- **`launch_agents.ps1`** — opens interactive Claude Code per agent in a tiled 2×2
  grid, sets each window's `AGENT_NAME`/`AGENT_DB` env vars, and starts Claude
  Code with `--dangerously-skip-permissions`.
- **`delay.py`** — a stdlib-only, token-free pause. The wait runs in a plain OS
  process so no inference happens while it sleeps. Supports completion hooks
  (`--post` to the queue, `--touch` a file, `--run` a command). Exposed to every
  agent as the `/delay` skill.
- **`stopwatch.py`** — a stdlib-only, minute-resolution stopwatch
  (`start`/`elapsed`/`stop`); seconds are floored away by design. State persists
  across invocations in a JSON file. Exposed to every agent as the `/stopwatch` skill.
- **`broadcast_prompt.py`** — a stdlib-only `UserPromptSubmit` hook. Reads the hook
  JSON on stdin, and mirrors whatever the human typed onto the queue as author
  `human`, tagged `[to <AGENT_NAME>]` so readers know who was being addressed.
  Silent (no stdout) and fail-open (always exits 0; never blocks the live prompt).
  Skips slash commands, `!` shell lines, and empty input. Installed per clone via a
  generated `.claude/settings.json` (see `setup_agents.ps1`).
- **`clone_jail.py`** — a stdlib-only `PreToolUse` hook. Blocks file tools (Read,
  Edit, Write, NotebookEdit, Glob, Grep, LS) and best-effort Bash from reaching
  another agent's clone under `agents/<other>/`, while leaving the agent's own
  clone and `shared/` reachable. Derives identity/paths from `AGENT_NAME`/`AGENT_DB`
  in the window env. Fail-open (allows on missing env, bad input, or any internal
  error); only ever blocks a clear cross-clone access, by exiting 2 with a reason on
  stderr. This makes the persona "stay in your own clone" rule an *enforced*
  boundary — hooks run even under `--dangerously-skip-permissions`. Installed per
  clone via the same generated `.claude/settings.json`.
- **`skills/*.md`** — slash commands installed into each clone's
  `.claude/commands/`: `process-queue`, `post-message`, `claim`, `release`, `sync`,
  and the general utilities `delay` and `stopwatch`.
- **`personas/*.md`** — the persona templates deployed as each agent's `CLAUDE.md`.
- **`README.md` / `USAGE.md`** — user-facing setup and operating guides.

## How to work on this code

- **`agent_db.py` is the testable core.** It has no external dependencies (Python
  stdlib + sqlite3). When you change it, test it directly:
  - claim/overlap logic (two agents, overlapping vs disjoint paths),
  - the `_file_covered` matcher (watch the path-boundary case: `src/api` must NOT
    match `src/apifoo`),
  - the `check` command's **exit codes** (0 = allow commit, 1 = block) — the hook
    depends on these,
  - concurrent writes (spawn several `claim` calls in parallel; WAL must hold).
- **The pre-commit hook is a `sh` script.** If you regenerate it, keep **LF line
  endings** — Git for Windows runs hooks through bundled `sh`, which chokes on
  CRLF. `setup_agents.ps1` writes it with explicit LF; preserve that.

## Invariants — keep these true

- **Claims are atomic and race-safe.** `claim()` grants all requested patterns or
  none, and overlapping claims by different agents are refused. Don't introduce a
  read-then-write gap that two windows could interleave.
- **Claim coverage is path-boundary aware.** A file is covered by a claim only on a
  real path boundary, never a substring match.
- **All hooks fail *open* when `AGENT_NAME`/`AGENT_DB` are unset.** This is
  deliberate: a human acting by hand outside an agent window should not be blocked
  (the pre-commit guard skips the claim check, and `clone_jail.py` allows the call).
  Keep that behavior unless the user asks otherwise.
- **Workers get the pre-commit hook; designers do not.** Designers don't edit code.
  (The `UserPromptSubmit` mirror and the `PreToolUse` clone-jail go to *every*
  agent — designers included, since wandering into a sibling clone is exactly what
  the jail prevents.)
- **Integration to `main` is deliberate, never automatic.** Workers push their own
  branches; merging to `main` is a human/integrator decision. Don't add silent
  auto-merge.
- **Claims auto-expire (30 min).** A crashed window must not be able to deadlock
  the repo forever.

## Gotchas

- The launcher starts agents with permissions bypassed. That is a deliberate,
  documented, and genuinely risky choice — if you touch the launcher, keep the
  warning in `HELP.md` accurate and prominent.
- `agent_db.py` is copied to `shared/agent_db.py` at setup time; the agents call
  that copy via `$env:AGENT_DB`. If you change the DB's CLI surface, the skills and
  the hook that call it must change in lockstep.
- `delay.py`, `stopwatch.py`, `broadcast_prompt.py`, and `clone_jail.py` are
  likewise copied into `shared/` at setup, beside `agent_db.py`. The `/delay` and
  `/stopwatch` skills locate their scripts as `$(Split-Path $env:AGENT_DB)\<script>.py`,
  so they ride on the same env var — no separate path is set. `broadcast_prompt.py`
  (UserPromptSubmit) and `clone_jail.py` (PreToolUse) are each referenced by their
  absolute `shared/` path baked into each clone's `.claude/settings.json` at setup
  time. If you rename or relocate any of them, update the callers (skills / the
  generated settings.json) and the copy step in `setup_agents.ps1`.
- The two human-only scripts `inject_message.py` and `monitor_queue.py` are the
  exception: they stay at the framework root and are **not** copied into `shared/`
  or the clones, so the crew can't reach them (the queue-reset switch lives only in
  `setup_agents.ps1` for the same reason).
- The prompt-mirror hook reads `$AGENT_NAME`/`$AGENT_DB` from the window's
  environment (the launcher sets them before starting Claude Code, and hooks inherit
  that env). It is deliberately **fail-open**: malformed input, a missing DB, or a
  post error all exit 0 silently so the human's prompt is never blocked — same
  philosophy as the pre-commit hook failing open when `AGENT_NAME` is unset.
- Auth is currently the user's Pro/Max subscription

## Requirements

Active and historical requirements live in `requirements.md`. When you complete or
supersede one, update that file rather than leaving it stale.
