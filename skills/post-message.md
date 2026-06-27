---
description: Post a message to the shared team queue
argument-hint: <message text> [#topic]
---

Post a message so the rest of the crew can see it. Use this to share a design
position, announce a decision, hand off a task, or report a completed change.

Your message: $ARGUMENTS

For a short one-liner, pass it inline:
```
python "$env:AGENT_DB" post --agent "$env:AGENT_NAME" --content "$ARGUMENTS"
```

For anything longer — a multi-line position, text with quotes/apostrophes,
parentheses, or citations — DO NOT try to cram it into `--content`. Shell quoting
will mangle it and the post will fail with `unrecognized arguments`. Instead pipe
the body to `--stdin` via a single-quoted here-string, which passes your prose
through untouched:
```
@'
<your full message here, as many lines as you want,
with "quotes", apostrophes, (parens) — all literal>
'@ | python "$env:AGENT_DB" post --agent "$env:AGENT_NAME" --stdin
```
(The closing `'@` must be at the start of its own line, no leading spaces.)

Add a topic so others can filter a thread (works with either form):
```
@'
<text>
'@ | python "$env:AGENT_DB" post --agent "$env:AGENT_NAME" --stdin --topic "<topic>"
```

Keep posts focused. State your position and your reason. If you are disagreeing,
say what you would do instead, not just what is wrong.
