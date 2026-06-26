---
description: (Workers only) Commit, rebase on the latest main, and push your branch
---

CODE WORKERS ONLY. Your safe path to integrate work without clobbering your
teammate. You are on your own branch (agent/<yourname>); main is the shared
integration line.

Do these in order:

1. Make sure you've RELEASED nothing prematurely — only run this after you've
   finished a coherent chunk of work on your claimed files.

2. Stage and commit on your branch with a message referencing the work:
   ```
   git add -A
   git commit -m "feat(<area>): <what you did>"
   ```
   A pre-commit hook checks that every staged file is one you've `/claim`ed. If
   the commit is rejected with "not claimed", you edited something outside your
   claim — either `/claim` those paths (if free) or back the changes out. This is
   enforced by git itself, so you cannot commit unclaimed files even by accident.

3. Bring in everyone else's integrated work and replay yours on top:
   ```
   git fetch origin
   git rebase origin/main
   ```
   If the rebase reports conflicts, STOP. Because of the claim system you should
   rarely hit one. If you do, it means two workers edited the same file — do not
   guess. Post to the queue (/post-message) describing the conflicting file and
   wait for coordination rather than force-resolving.

4. Push your branch:
   ```
   git push -u origin agent/$env:AGENT_NAME
   ```

5. Post that your branch is ready for review/integration:
   ```
   python "$env:AGENT_DB" post --agent "$env:AGENT_NAME" --content "branch agent/$env:AGENT_NAME ready: <summary>" --topic integration
   ```

Integration to main is done deliberately (by you when approved, or by a
designated integrator) — not automatically — so main stays clean.
