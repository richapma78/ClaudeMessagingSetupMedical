# USAGE — Claude Code Crew

A practical guide to running the multi-agent Claude Code setup: what each script
does, the exact commands, how to drive the windows day to day, and how to recover
when something goes sideways.

> Read the **⚠️ SECURITY WARNING** section before your first launch. The agents
> start with permissions bypassed — they can run shell and git commands without
> asking you first.

---

## ⚠️ SECURITY WARNING — read this first

`launch_agents.ps1` starts every Claude Code window with the
**`--dangerously-skip-permissions`** flag.

**What that means in plain terms:** normally Claude Code pauses and asks for your
approval before it runs a shell command, edits a file, deletes something, or does
anything with side effects. That flag turns the asking **off**. Each of the four
windows can run `git`, PowerShell, file deletes, network calls, package installs —
**anything available in that shell — with no prompt and no confirmation.** Four
windows. All at once. Unattended if you walk away.

**This is genuinely dangerous. Treat it that way.**

Do this to stay safe:

- **Only ever point this at a repository and a machine you trust.** A malicious or
  even just confused agent can run destructive commands. There is no undo prompt.
- **Each agent is scoped to its own clone** under `agents\<name>\`, which limits
  the blast radius — but a shell can still reach outside that folder. Do not run
  this on a machine with sensitive files, production credentials, or access to
  systems you can't afford to have touched.
- **Agents are fenced out of each other's clones.** A `PreToolUse` hook
  (`clone_jail.py`, installed into every clone) blocks an agent's file tools — and,
  best-effort, Bash — from reading or editing another agent's `agents\<other>\`
  folder, so a confused agent can't pick up the wrong persona by reading a sibling's
  `CLAUDE.md`. Its own clone and the `shared\` folder stay fully usable. This holds
  even with the bypass flag on (hooks always run). Note: Bash is only best-effort —
  the structured file tools are the reliable fence; it is not a security sandbox
  against a determined agent.
- **Don't run it as Administrator.** Use a normal user account so the OS itself
  limits what a runaway command can do.
- **Prefer a dedicated dev box, VM, or throwaway environment** for anything beyond
  a trusted personal project. A VM you can snapshot is ideal.
- **Watch the windows.** "Interactive" means you can see what each agent is doing.
  Don't start a long autonomous run and leave the room the first several times —
  learn how your agents behave before you trust them unattended.
- **The remote is real.** Workers `git push` to your actual GitHub repo. Bad work
  can land on a branch (never `main` automatically — see below — but still real).
  Keep backups / branch protection on `main`.

If any of that makes you uncomfortable for your situation, **don't use the bypass
flag.** Open `launch_agents.ps1` and delete the line `$bypass = "--dangerously-skip-permissions"`
content (set `$bypass = ""`). You'll then approve each action manually in every
window — slower, but you're in control of every step.

---

## What the two scripts are for

| Script | When you run it | What it does |
|---|---|---|
| `setup_agents.ps1` | **Once**, at the start (and again only if you change the roster) | Clones your repo once per agent, puts workers on their own branches, installs the skills and each agent's persona file. |
| `launch_agents.ps1` | **Every working session** | Opens one interactive Claude Code window per agent, each pointed at its own clone (arrange the windows yourself). |

Think of `setup` as building the workshop and `launch` as opening it for the day.

---

## Step 1 — Prerequisites (one-time)

Make sure these are installed and working in PowerShell:

```powershell
git --version          # any recent git
python --version       # 3.10+
claude --version       # Claude Code installed and on PATH
```

Sign in to Claude Code once, interactively, so your Pro/Max subscription is
authenticated (the launcher relies on this — it does not handle login):

```powershell
claude
# follow the sign-in prompt, then exit once you're logged in
```

Put all the crew files in one folder, e.g. `C:\Projects\crew\`:
```
crew\
  agent_db.py
  setup_agents.ps1
  launch_agents.ps1
  inject_message.py   (human-only: post one steering message)
  monitor_queue.py    (human-only: live queue feed + type to post)
  onboarding.md  (project context you fill in; copied into every clone)
  skills\        (the 5 .md skill files)
  personas\      (the 5 .md persona files)
```

> **PowerShell may block scripts the first time.** If you see
> "running scripts is disabled on this system," allow local scripts for your user:
> ```powershell
> Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
> ```
> This permits local scripts you wrote while still blocking unsigned downloaded
> ones. Run it once.

---

## Step 2 — Setup (run once)

**Before you run setup, fill in `onboarding.md`.** This is where you give the crew
the context they need about the target project — the goal, key constraints,
conventions to follow, and where to start. Setup copies `onboarding.md` into the
root of every agent's clone, so each agent can read it. It starts empty; write
whatever you'd tell a new teammate on day one. (Edited it after a run? Re-run setup
to push the new copy into the existing clones.)

```powershell
cd C:\Projects\crew
.\setup_agents.ps1 -RepoUrl "https://github.com/you/yourproject.git"
```

What you'll get:
```
agents\designer_pragmatist\    clone + CLAUDE.md + skills
agents\designer_purist\        clone + CLAUDE.md + skills
agents\designer_skeptic\       clone + CLAUDE.md + skills
agents\worker_a\               clone on branch agent/worker_a
agents\worker_b\               clone on branch agent/worker_b
agents\<each>\onboarding.md    your onboarding.md, copied in for the agent to read
shared\agent_db.py             the copy the agents call
state\crew.json                roster manifest the launcher reads
```

**Change the roster** (optional):
```powershell
.\setup_agents.ps1 -RepoUrl "..." -Designers alice,bob,carol -Workers buildA,buildB
```

Re-running `setup_agents.ps1` later is safe: it leaves existing clones alone and
only refreshes the skills and persona files. If you edit a persona, re-run setup
to push the change into the clones.

---

## Step 3 — Launch (every session)

```powershell
.\launch_agents.ps1
```

This opens **one window per agent** (every folder setup created), each titled
`CC: <agent>`. Windows open wherever the OS places them — arrange/tile them
yourself. To launch only a subset:

```powershell
# design phase: all three designers + one worker watching
.\launch_agents.ps1 -Only designer_pragmatist,designer_purist,designer_skeptic,worker_a

# build phase: both workers, two designers on hand
.\launch_agents.ps1 -Only worker_a,worker_b,designer_purist,designer_skeptic
```

Other options:
```powershell
.\launch_agents.ps1 -Max 4                      # first 4 from the roster
.\launch_agents.ps1 -DryRun                     # show what would launch, open nothing
.\launch_agents.ps1 -ClaudeCmd "claude.cmd"     # if your launch command differs
```

Each agent opens as its own window (a separate Windows Terminal window when
available), so you can move, resize, snap, or maximize them however suits you.

The launcher also opens **one extra window for you**: a `CC: human (control)`
PowerShell terminal running the live queue monitor (`monitor_queue.py`). Use it to
watch the whole conversation and post steering messages by just typing them. Add
`-NoControl` if you only want the agent windows:

```powershell
.\launch_agents.ps1 -NoControl                  # agent windows only
```

---

## How to interact, day to day

Each window is a **live Claude Code session**. You can talk to that persona in
plain English, and you can invoke the shared skills (slash commands) in any
window:

| Command | Who | What it does |
|---|---|---|
| `/process-queue` | all | Read new team messages; act on the ones meant for this agent |
| `/post-message <text>` | all | Post to the shared queue so others see it |
| `/claim <path-glob>` | workers | Lock files before editing them |
| `/release` | workers | Unlock when done |
| `/sync` | workers | Commit, rebase on `main`, push this agent's branch |

### A normal session, start to finish

1. **Kick off the design debate.** Launch the three designers. In one window, give
   them the problem in plain English (or `/post-message` the requirement). In each
   designer window, run `/process-queue` so they see each other's posts, then let
   them argue via `/post-message`. Nudge them ("designer_skeptic, does that scale?")
   until they converge and one posts a summary tagged `#design-agreed`.

2. **Hand off to the workers.** Launch the workers. In each, `/process-queue` —
   they'll pick up the agreed design. Tell each worker which part to build (or let
   the design assign it).

3. **Workers build without colliding.** Each worker `/claim`s the narrow set of
   files it needs *before editing*, implements, then `/sync` to push its branch,
   then `/release`. If a claim is refused, that area belongs to the other worker —
   they coordinate via `/post-message` or take different files.

4. **You integrate.** Workers push to their own branches; nothing lands on `main`
   automatically. Review the branches and merge the approved one(s) to `main`
   yourself (or appoint one agent as the integrator). Other workers `/sync` to
   pick up the integrated state.

### Steering from outside the windows

The fastest way is the **control terminal** the launcher opens for you
(`CC: human (control)`): it shows the live queue and posts whatever you type as
author `human`. End a line with ` #topic` to tag a thread; type `/quit` to drop to
a normal shell.

From any other plain terminal you have two human-only helpers (they live at the
framework root and are **never** copied into the agents' clones, so only you can
run them):

```powershell
cd C:\Projects\crew
python monitor_queue.py                                  # live feed + type to post
python inject_message.py "Drop GraphQL, go REST" --topic steering   # one-shot post
python inject_message.py --to worker_a "rebase before you push"     # address one agent
echo "a long, multi-line note" | python inject_message.py --stdin   # piped body
```

Then tell the relevant windows to `/process-queue` and they'll see it. (The old
`python shared\agent_db.py post --agent human ...` form still works too — the
helpers above are just friendlier wrappers around it.)

### Inspecting state yourself

```powershell
python shared\agent_db.py read --since 0        # whole conversation
python shared\agent_db.py locks                 # who holds which file claims
```

---

## The collision guarantee (why two workers are safe)

Before a worker edits a file, it must `/claim` it. The claim is recorded in the
shared database; any overlapping claim by the *other* worker is refused. So the
two workers are physically steered onto disjoint files, which keeps `git rebase`
trivial and prevents the classic two-agents-edit-the-same-file merge mess.

- Claims **auto-expire after 30 minutes**, so a crashed window can't lock the repo
  forever.
- If a `/sync` rebase ever *does* report a conflict, the skill tells the worker to
  **stop and coordinate via the queue**, not to guess at a resolution.
- The database uses WAL mode, so all four windows read and write at once safely.

### Enforced by git, not just instructions

Each **worker** clone has a `pre-commit` hook installed automatically by setup. On
every `git commit`, it asks the coordination DB whether all staged files are
claimed by that worker. If any aren't, **git aborts the commit** with a message
telling the worker which files to `/claim`. So the claim rule is mechanical — a
worker physically cannot commit an unclaimed file, even if it ignores its
instructions. (Manual commits where `AGENT_NAME`/`AGENT_DB` aren't set skip the
check, so you can still commit by hand outside an agent window.)

---

## Troubleshooting

**"running scripts is disabled on this system"** — run the `Set-ExecutionPolicy`
line from Step 1.

**A window opens but `claude` errors / isn't found** — `claude` isn't on PATH in a
fresh shell, or the command differs. Test `claude --version` in a plain PowerShell
window; if it fails, fix PATH or pass `-ClaudeCmd` with the right command.

**Windows all open in one place / overlap** — that's expected; the launcher leaves
placement to the OS. Drag, snap (Win+arrows), or use Windows' "Cascade / Show
windows side by side" (right-click the taskbar) to arrange them.

**A skill says it can't find the database / `$env:AGENT_DB`** — that env var is set
by the launcher inside each window. If you opened a window by hand, set it first:
```powershell
$env:AGENT_NAME = "worker_a"
$env:AGENT_DB   = "C:\Projects\crew\shared\agent_db.py"
```

**A claim is stuck / agent crashed holding locks** — wait for the 30-minute expiry,
or clear that agent's claims manually:
```powershell
python shared\agent_db.py release --agent worker_a --all
```

**A worker's commit is rejected with "not claimed"** — that's the pre-commit hook
working as intended: the worker tried to commit a file it hadn't `/claim`ed. In
that window, `/claim` the listed paths (if free) or back out those edits. To commit
by hand yourself, the hook is skipped when `AGENT_NAME`/`AGENT_DB` aren't set.

**Reset just the message queue** (keeps file-lock claims, clones, and code) — the
human-only setup switch:
```powershell
.\setup_agents.ps1 -ResetQueue
```
The agents themselves have no way to do this; clearing the queue (or releasing
locks) is deliberately a human-only action.

**Reset the whole conversation and locks** (keeps your clones and code) — delete
the coordination DB; it's recreated empty on next use:
```powershell
Remove-Item .\shared\state\coord.db* -Force
```

**Start a clone over** — delete its `agents\<name>\` folder and re-run
`setup_agents.ps1`.

---

## Billing reminder

These windows run on your **Pro/Max subscription** via interactive Claude Code.
Interactive use is fine, but heavy, continuous autonomous queue-processing across
four windows is the kind of programmatic usage Anthropic has changed billing rules
on more than once in 2026. Watch your usage on long sessions, and check the current
billing page before relying on it heavily. If you hit limits, switch the launcher
to per-instance **API keys** instead of subscription auth.
