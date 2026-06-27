# Requirements — Crew Orchestration Framework

A living, editable list. This is the framework's own requirements (the messaging-
queue/orchestration code), **not** the requirements of whatever project the crew
builds — those live in the target repo.

## How to use this file

- `- [ ]` an open requirement &nbsp;·&nbsp; `- [x]` a met one;
- To retire a requirement, strike it through with `~~...~~` and add a one-line
  reason under it, rather than deleting it — the history is useful.
- Add new requirements under the right heading. Prefer stating an **invariant**
  ("two workers never edit the same file") over naming an implementation ("use a
  SQLite lock table") — it leaves room to be right and ages better.
- Keep each bullet to one checkable idea.

---

## Coordination & safety

- [x] Agents communicate through a single shared queue.
- [x] Read state is per-agent, not global: marking a message processed clears it only from that agent's queue, so an all-hands message addressed to several agents stays visible to each until they each handle it. (Was a global `processed` flag; now a per-agent `reads` table.)
- [x] Posting a message never fails on the content itself — arbitrary prose (newlines, quotes, apostrophes, parentheses, citations) survives intact, with no shell-quoting gymnastics required of the agent. *(`post` accepts `--stdin`; the `/post-message` skill pipes a here-string to it for any multi-line body.)*
- [x] Two code workers never edit the same file simultaneously.
- [x] File claims are atomic — all requested paths granted, or none.
- [x] Overlapping claims by different workers are refused.
- [x] Claim coverage matches on path boundaries, not substrings.
- [x] A crashed agent cannot hold a lock forever (claims auto-expire).
- [x] Multiple windows can read/write the coordination store concurrently without corruption.
- [x] A worker cannot **commit** a file it has not claimed (enforced by git, not just instructions).
- [x] Each agent stays in its own clone and identity: personas forbid navigating into another agent's sibling folder, reading another agent's `CLAUDE.md`, or posting as/taking over another role. *(Persona instruction only — not enforced under `--dangerously-skip-permissions`; a PreToolUse "jail" hook would make it hard enforcement.)*
- [x] Cross-clone access is *enforced*, not just instructed: a `PreToolUse` hook (`clone_jail.py`) blocks file tools (and best-effort Bash) from reaching another agent's clone, while leaving the agent's own clone and `shared/` reachable. Works even under `--dangerously-skip-permissions`. *(Bash remains a best-effort residual gap — see clone_jail.py.)*
- [ ] A worker is warned (not just blocked) when it *edits* an unclaimed file, before commit time.
- [ ] Stale-claim expiry window is configurable per project (currently fixed at 30 min).

## Crew setup & lifecycle

- [x] Each agent gets its own clone of the target repo.
- [x] Each worker operates on its own long-lived branch.
- [x] Each agent receives a role persona and the shared skills automatically.
- [x] Re-running setup refreshes skills/personas without destroying existing clones.
- [ ] A single command tears the crew down cleanly (close windows, optional clone cleanup).
- [x] Roster (which/how many designers and workers) is editable without re-cloning everyone (roster derives from `personas\`; re-running setup clones only new agents and leaves existing clones intact).

## Launch & interaction

- [x] Agents launch as interactive windows a human can talk to.
- [x] Four agents tile into a 2×2 grid automatically.
- [x] Each window knows its own identity and how to reach the shared store.
- [x] A human can post a steering message into the queue from outside any window.
- [x] The launcher opens a dedicated human control terminal: a live queue feed you can also type steering messages into (`monitor_queue.py`; `-NoControl` to skip). One-shot posting is also available via `inject_message.py`.
- [x] More than four agents are handled gracefully (launcher detects every provisioned folder and opens one window per agent — none dropped; `-Max`/`-Only` focus a subset). Auto-arranging the windows into a grid is deferred as a nice-to-have (see parking lot).
- [ ] Window layout survives a window being closed and relaunched.

## Design-phase collaboration

- [x] Multiple persona designers can debate an approach through the queue.
- [x] Designers reach and record an explicit agreement the workers can pick up.
- [ ] "Design agreed" is detectable programmatically, not just by a human reading the thread.
- [ ] A design decision, once agreed, is surfaced to workers as a binding constraint they can't silently ignore.

## Integration

- [x] Nothing lands on `main` automatically; integration is a deliberate act.
- [x] Resetting the message queue (and releasing others' locks) is a human-only act — the agents have no skill or CLI command for it. Queue reset is `setup_agents.ps1 -ResetQueue`.
- [ ] An optional integrator role/agent merges approved branches on request.
- [ ] A real rebase conflict halts the worker and routes to coordination rather than a guessed resolution. *(documented in the sync skill; not yet enforced in code)*

## Auth & cost

- [x] Runs on the user's Pro/Max subscription with no API key in the scripts.
- [ ] An opt-in API-key mode for per-instance billing when subscription limits bite.
- [ ] Prompt-caching guidance/wiring to reduce token burn on the large shared context.

## Docs & maintainability

- [x] A README explains setup and the file map.
- [x] A USAGE guide covers day-to-day operation and the permission-bypass warning.
- [x] A maintainer CLAUDE.md distinguishes framework-maintainer from crew-agent roles.
- [x] The testable core (`agent_db.py`) has no third-party dependencies.
- [ ] An automated test script exercises claim/queue/check so regressions are caught before a live run.

---

## Superseded / decided against

Kept on purpose, so the reasoning isn't lost.

- ~~Block unclaimed edits at the filesystem level (a file watcher).~~
  Decided the **commit gate** is the right enforcement point — commits are what
  reach the shared repo and cause merge pain; watching every keystroke is overkill.
- ~~Run the agents headless, churning the queue unattended.~~
  Chose **interactive** windows instead, so the human can watch and steer; the
  agents act on the queue when invoked rather than as autonomous daemons.

---

## Parking lot (ideas, not yet requirements)

- ~~A read-only "observer" window that just tails the queue and lock state live.~~
  Largely delivered by the human control terminal (`monitor_queue.py`), which tails
  the queue live (it also lets you post). A pure read-only / lock-state view is the
  remaining slice.
- Per-agent token/usage reporting surfaced into the queue.
- A `message.md`-style file-drop steering mechanism (as in the API pipeline).
- Auto-tiling the launched agent windows into a grid. Deferred: on Windows 11 the
  default terminal (Windows Terminal) hands console launches off unpredictably and
  rewrites/merges windows, so reliable scripted tiling is fiddly. Windows open
  wherever the OS places them for now; the user arranges them. Revisit later (e.g.
  the Win32 `TileWindows`/`MoveWindow` APIs, or WT pane layouts via `wt`).
