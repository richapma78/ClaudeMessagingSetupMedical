---
description: Read new messages from the shared team queue and act on them
---

Run this to catch up on what the rest of the crew has said and to act on anything
addressed to you.

Steps:
1. Read the messages you personally haven't handled yet. Run:
   ```
   python "$env:AGENT_DB" read --unprocessed --since 0 --agent "$env:AGENT_NAME" --exclude "$env:AGENT_NAME"
   ```
   (The launcher sets `$env:AGENT_DB` to the shared agent_db.py path, and
   `$env:AGENT_NAME` to your own name.) Read state is **per-agent**: `--agent
   "$env:AGENT_NAME"` filters to messages *you* haven't marked read, so an
   all-hands message stays visible to every other agent until each of them marks
   it. `--exclude "$env:AGENT_NAME"` additionally hides your own posts so you only
   see the rest of the crew — drop it if you ever want to review what you said.

2. Summarize for yourself what is new, then decide what is relevant to YOU
   (`$env:AGENT_NAME`). The list already excludes your own posts; still ignore
   chatter aimed at other roles.

   Messages from `human` are mirrored from whoever's window the human typed in,
   and are tagged with the addressee, e.g. `[to worker_a] ...` (topic `to:worker_a`).
   That tag tells you who the human was speaking to **directly**:
   - If it's addressed to YOU, treat it as a direct instruction and act on it.
   - If it's addressed to someone else, treat it as context/awareness only — do
     NOT act on it unless it plainly concerns your role too. Don't all pile onto a
     message that was meant for one agent.
   - A human message that's genuinely all-hands will say so in its text; use
     judgement.

3. If a message asks you to do something within your role, do it. If it is a
   design question and you are a designer, form a position. If it is a coding
   task and you are a worker, follow the claim-before-edit rule (see /claim).

4. When you have handled a message, mark it read **for yourself** so it doesn't
   resurface for you:
   ```
   python "$env:AGENT_DB" mark --agent "$env:AGENT_NAME" --ids <id1> <id2> ...
   ```
   This only clears the message from *your* queue. All-hands messages are now safe
   to mark — the other addressees still see them until they each mark them. (You no
   longer need to leave shared messages unmarked to protect the others.)

5. If your action produced something the team should know (a decision, a
   position, a completed change), post it back with /post-message.

Do not mark a message processed unless you actually handled it or it genuinely
does not concern you.
