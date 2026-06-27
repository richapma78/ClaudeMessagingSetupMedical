# Requirements — <Project Name>

> **Designers: this is your template.** Copy it to `requirements.md` in the target
> repo and keep it current as the design discussion converges. This file tracks the
> requirements of the **project the crew is building**, *not* the orchestration
> framework that launched you. State *what* must be true, not *how* the workers will
> build it.

A living, editable list. Update it as the design is debated and agreed on the queue,
so the workers have a single, authoritative source for what they're implementing.

## How to use this file

- `- [ ]` an open requirement &nbsp;·&nbsp; `- [x]` a met one.
- To retire a requirement, strike it through with `~~...~~` and add a one-line
  reason under it, rather than deleting it — the history is useful.
- Add new requirements under the right heading. Prefer stating an **invariant**
  ("a user can never see another user's data") over naming an implementation
  ("add a `tenant_id` column") — it leaves room to be right and ages better.
- Keep each bullet to one checkable idea.
- When designers reach an explicit agreement on the queue, fold that decision into
  the relevant heading here so it becomes a binding constraint the workers pick up,
  not a thread someone has to re-read.
- Record decisions you rejected under **Superseded / decided against** with the
  reasoning, so the same debate isn't reopened later.

## How to format it

- One `#` H1 title naming the project; replace `<Project Name>` above.
- Group requirements under `##` headings by area of concern (rename/add/remove the
  example headings below to fit the project — they are a starting point, not a rule).
- Within a heading, one `- [ ]`/`- [x]` checkbox bullet per requirement.
- Use a `---` rule to separate the active list from the **Superseded** and
  **Parking lot** sections at the bottom.
- Keep wording outcome-focused and testable: a reader should be able to tell whether
  the requirement is met by observing the product, not by reading the code.

---

## <Area of concern, e.g. Core behavior>

- [ ] <An invariant or capability the product must have.>
- [ ] <Another, one checkable idea per line.>

## <Area of concern, e.g. Data & safety>

- [ ] <...>

## <Area of concern, e.g. Interface / UX>

- [ ] <...>

---

## Superseded / decided against

Kept on purpose, so the reasoning isn't lost.

- ~~<A requirement or approach the designers ruled out.>~~
  <One line on why it was dropped.>

---

## Parking lot (ideas, not yet requirements)

- <An idea raised in design discussion that isn't yet a committed requirement.>
