# Claude Code Crew — multi Claude instance setup

Four+ interactive Claude Code windows that collaborate through a shared SQLite
database: a message queue for discussion/steering, and a file-lock claim table so
the code workers never collide.

```
3 designers  ──debate design──▶  #design-agreed  ──▶  2 workers implement
   (no code)        via queue                          (claim → edit → push)
                         │                                     │
                         └──────────  shared coord.db  ────────┘
                              messages + file-lock claims
```

## Files

| File | What it is |
|---|---|
| `agent_db.py` | The coordination DB: queue + claim table. Also a CLI the skills call. |
| `delay.py` | Token-free pause (a wait that runs zero inference). Every agent's `/delay` skill. |
| `stopwatch.py` | Minute-resolution stopwatch (start/elapsed/stop). Every agent's `/stopwatch` skill. |
| `broadcast_prompt.py` | UserPromptSubmit hook: mirrors whatever you type in a window onto the shared queue (as `human`, tagged with that window's agent). |
| `setup_agents.ps1` | One-time: clones the repo per agent, installs skills + persona CLAUDE.md. Also `-ResetQueue` to wipe the message queue between sessions (human-only). |
| `launch_agents.ps1` | Opens interactive Claude Code per agent, plus a human **control terminal** (live queue monitor). |
| `inject_message.py` | **Human-only.** Post one steering message to the queue from a plain terminal. Not given to the agents. |
| `monitor_queue.py` | **Human-only.** Live feed of the queue + type messages straight in. The control terminal runs this. |
| `skills/` | Slash commands installed into each clone: process-queue, post-message, claim, release, sync, plus the general-purpose delay, stopwatch. |
| `personas/` | Per-agent CLAUDE.md templates (3 designers, 2 workers). |
| `onboarding.md` | Project context for the crew. **Edit this before running setup** — it's copied into every agent's clone for them to read. |

## Prerequisites

- Windows with PowerShell, `git`, `python`, and Claude Code installed (`claude` on PATH).
- Logged into Claude Code with your Pro/Max subscription (`claude` once, interactively, to sign in).
- The scripts, `agent_db.py`, `skills/`, and `personas/` all sitting in one folder.

## Setup (run once)

> **First, fill in `onboarding.md`.** Put whatever the crew should know about the
> target project — goals, constraints, conventions, where to start. Setup copies it
> into the root of every agent's clone, so each agent has it on hand to read. Edit
> it *before* you run setup; re-run setup after any later edits to push the update
> into existing clones.

```powershell
.\setup_agents.ps1 -RepoUrl "https://github.com/you/yourproject.git"
```

This creates:
```
agents\designer_pragmatist\   (clone, CLAUDE.md, .claude\commands\)
agents\designer_purist\
agents\designer_skeptic\
agents\worker_a\              (clone on branch agent/worker_a)
agents\worker_b\              (clone on branch agent/worker_b)
agents\<each>\onboarding.md   (your onboarding.md, copied in for the agent to read)
shared\agent_db.py
shared\delay.py               (token-free pause; every agent's /delay)
shared\stopwatch.py           (minute stopwatch; every agent's /stopwatch)
shared\broadcast_prompt.py    (UserPromptSubmit hook; mirrors your prompts to the queue)
state\coord.db                (created on first DB use)
state\crew.json
```

By default the roster is **derived from the `personas\` folder** — every
`personas\*.md` becomes an agent (files named `worker*` are code workers, the rest
designers). Add a persona file and re-run setup to add an agent. Override the
auto-detection explicitly with `-Designers` and `-Workers`:
```powershell
.\setup_agents.ps1 -RepoUrl "..." -Designers a,b,c -Workers w1,w2
```

## Launch

```powershell
.\launch_agents.ps1
```

Detects **every agent folder setup created** under `agents\` and opens one
interactive Claude Code window per agent (`--dangerously-skip-permissions`). Each
opens as its own window (a separate Windows Terminal window when available), titled
`CC: <agent>` so they're easy to tell apart. Window placement is left to the OS —
**arrange/tile them yourself** however you like. The roster follows whatever you
set up — there's no fixed four.

It also opens **one extra window for you** — a `CC: human (control)` PowerShell
terminal running the live queue monitor (`monitor_queue.py`). Watch the crew talk
there and type steering messages straight in (they post as author `human`). Pass
`-NoControl` to skip it.

Useful flags:

```powershell
.\launch_agents.ps1 -DryRun                 # print who'd launch, open nothing
.\launch_agents.ps1 -NoControl              # agent windows only, no control terminal
.\launch_agents.ps1 -Max 4                  # cap to the first N agents
.\launch_agents.ps1 -Only designer_pragmatist,designer_purist,worker_a,worker_b
```

> Use `-Only` or `-Max` to launch a focused subset, and `-DryRun` first to preview
> what would open.

## How you use it

Each window is a live Claude Code session. In any window you can talk to that
persona directly, or invoke the shared skills:

- `/process-queue` — read new team messages and act on the ones for this agent
- `/post-message <text>` — post to the shared queue
- `/claim <path-glob>` — (workers) lock files before editing
- `/release` — (workers) unlock when done
- `/sync` — (workers) commit, rebase on main, push your branch
- `/delay <dur>` — token-free pause; optional `--post`/`--touch`/`--run` hook on completion
- `/stopwatch start|elapsed|stop` — minute-resolution timer for your own work

**Typical flow:**
1. Launch the 3 designers. In each, `/process-queue` then have them debate via
   `/post-message`. Drive them until they converge and one posts `#design-agreed`.
2. Launch the workers. They `/process-queue` to pick up the agreed design,
   `/claim` disjoint file areas, implement, `/sync`, and post their branch ready.
3. You merge approved branches to `main` (or have a designated integrator do it).

You can also steer the crew from outside the agent windows. The `CC: human
(control)` terminal is already a live monitor you can type into; from any other
plain terminal you have two human-only helpers (kept at the framework root, never
copied into the agents' clones):
```powershell
python monitor_queue.py                              # live feed + type to post
python inject_message.py "switch to API keys" --topic steering   # one-shot post
python inject_message.py --to worker_a "rebase first"            # address one agent
```

**Resetting the queue.** Between sessions you can wipe the message history (and
nothing else — file-lock claims and clones stay) with a human-only setup switch:
```powershell
.\setup_agents.ps1 -ResetQueue
```
This is deliberately human-only: the agents have no skill or command to reset the
queue or release each other's locks.

**Talking to the crew just by typing.** Every clone gets a `UserPromptSubmit` hook
(`shared\broadcast_prompt.py`, wired via `.claude\settings.json`) that mirrors
whatever you type in that window onto the shared queue as author `human`. It's
tagged with the window you typed in — e.g. typing "rebase first" at `worker_a`
posts `[to worker_a] rebase first` (topic `to:worker_a`). The other agents see it
as **context about who you were addressing**, so they don't all act on a message
meant for one of them; only the addressee treats it as a direct instruction. Slash
commands (`/...`), shell passthroughs (`!...`), and empty input are not broadcast.
The prompt still reaches the agent in that window normally — this only mirrors a
copy to the team. (On a window's first launch Claude Code may note that hooks
loaded; if a window ever isn't broadcasting, check `/hooks`.)

## Why the workers don't collide

Before editing, a worker must `/claim` the paths it intends to touch. The claim
table (in `coord.db`, WAL mode so the windows write concurrently and safely)
rejects any claim that overlaps a path another worker already holds. So two
workers are physically steered onto disjoint files, and `git rebase` stays
trivial. Claims auto-expire after 30 minutes so a crashed window can't deadlock
the repo. If a rebase ever *does* report a conflict, the skills tell the worker to
stop and coordinate via the queue rather than guess.

## Important caveats

- **Billing:** these run on your Pro/Max subscription via interactive Claude Code.
  Heavy autonomous queue-churning is the "programmatic" usage pattern Anthropic
  has revised billing on repeatedly in 2026; interactive use is currently fine,
  but watch your limits and check the current billing page before long sessions.
  If you hit limits, switch to per-instance API keys.
- **`--dangerously-skip-permissions`:** every window can run shell + git without
  prompting. Only point this at a repo/project you trust.
- **Integration to `main` is deliberate, not automatic** — nothing auto-merges, so
  `main` stays clean. You (or an integrator agent) merge approved branches.
- **The `.ps1` scripts target Windows PowerShell 5.1+ and are best-effort tested**
  for syntax; run them once and watch the first launch. The window-tiling uses
  Win32 `MoveWindow`; if a window doesn't tile, it still opens — just move it.