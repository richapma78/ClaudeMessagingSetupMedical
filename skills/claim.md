---
description: (Workers only) Claim file paths before editing them to avoid collisions
argument-hint: <path-glob> [<path-glob> ...]
---

CODE WORKERS ONLY. You must claim a path before you edit it. This is how two
workers avoid touching the same files and creating merge conflicts.

Paths you want to claim: $ARGUMENTS

Run:
```
python "$env:AGENT_DB" claim --agent "$env:AGENT_NAME" --paths $ARGUMENTS
```

Interpreting the result:
- `"ok": true`  -> the listed paths are yours; you may edit them now.
- `"ok": false` -> one or more paths are held by another worker. The `conflicts`
  list shows who holds what. DO NOT edit those paths. Either:
    * claim a different, disjoint set of files, or
    * post to the queue (/post-message) to coordinate hand-off, or
    * work on something else until they release.

Rules:
- Claim the NARROWEST set of paths you need, not the whole tree — broad claims
  block your teammate unnecessarily.
- Claims auto-expire after 30 minutes so a crash can't deadlock the repo, but you
  should /release explicitly the moment you're done.
- Never edit a file you have not successfully claimed.
