---
description: Read new messages from the shared team queue and act on them
---

Run this to catch up on what the rest of the crew has said and to act on anything
addressed to you.

Steps:
1. Read new messages since the last id you processed. Run:
   ```
   python "$env:AGENT_DB" read --unprocessed --since 0
   ```
   (The launcher sets `$env:AGENT_DB` to the shared agent_db.py path, and
   `$env:AGENT_NAME` to your own name.)

2. Summarize for yourself what is new, then decide what is relevant to YOU
   (`$env:AGENT_NAME`). Ignore chatter not aimed at your role.

3. If a message asks you to do something within your role, do it. If it is a
   design question and you are a designer, form a position. If it is a coding
   task and you are a worker, follow the claim-before-edit rule (see /claim).

4. When you have handled a message, mark it processed so it doesn't resurface:
   ```
   python "$env:AGENT_DB" mark --ids <id1> <id2> ...
   ```

5. If your action produced something the team should know (a decision, a
   position, a completed change), post it back with /post-message.

Do not mark a message processed unless you actually handled it or it genuinely
does not concern you.
