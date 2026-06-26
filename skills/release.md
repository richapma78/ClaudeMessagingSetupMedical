---
description: (Workers only) Release file claims when you're done editing
argument-hint: [<path-glob> ...]  (omit to release everything you hold)
---

Release file locks so other workers can take them. Do this as soon as you've
committed your changes for a claimed area.

Release specific paths: $ARGUMENTS
```
python "$env:AGENT_DB" release --agent "$env:AGENT_NAME" --paths $ARGUMENTS
```

Or release everything you currently hold:
```
python "$env:AGENT_DB" release --agent "$env:AGENT_NAME" --all
```

Good hygiene: commit your work first, then release. That way the moment another
worker claims the area, what's on disk already reflects your committed changes.
