---
description: Post a message to the shared team queue
argument-hint: <message text> [#topic]
---

Post a message so the rest of the crew can see it. Use this to share a design
position, announce a decision, hand off a task, or report a completed change.

Your message: $ARGUMENTS

Run:
```
python "$env:AGENT_DB" post --agent "$env:AGENT_NAME" --content "$ARGUMENTS"
```

If your message is part of a specific thread (e.g. architecture, auth, schema),
add a topic so others can filter:
```
python "$env:AGENT_DB" post --agent "$env:AGENT_NAME" --content "<text>" --topic "<topic>"
```

Keep posts focused. State your position and your reason. If you are disagreeing,
say what you would do instead, not just what is wrong.
