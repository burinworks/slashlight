---
name: delete-comment
description: Find every code comment in Slashlight, categorise each one (tautology, excuse, stale, decision record), delete it, move decisions into ADRs and file the hacks as issues, then lower the comment-lint baseline. Use when asked to delete or audit comments, when scripts/lint-comments.py fails, or with a path to clean one file or folder.
argument-hint: "[path…]  (default: every file in .comment-baseline.json plus any file the lint flags)"
---

# /delete-comment

The repo bans code comments. `scripts/lint-comments.py` finds them (it skips strings, heredocs, shebangs, `// swift-tools-version` and `# vX.Y.Z` pin tags), and `.comment-baseline.json` lists the per-file counts that are still grandfathered. Counts only go down.

Docs live outside the repo, in the maintainer's notes folder:
`~/Documents/repos/second-brain/projects/my-spotlight/`
- ADRs: `architecture/adr/my-spotlight--adr-NNN-<slug>.md`
- Issues: `issues/my-spotlight--issue-NN-<slug>.md`
- Audit index: `architecture/my-spotlight--comment-audit.md`
- Log: append one line to `my-spotlight-log.md`

If that folder isn't there, ask where the docs go before writing anything.

## 1. List

```bash
python3 -I scripts/lint-comments.py --list $ARGUMENTS
```

No arguments: every file with comments. Read each comment with the code around it (at least the next declaration or statement). Group consecutive comment lines into one block.

## 2. Categorise every block

| Category | Test | Action |
|---|---|---|
| Tautology | The code, its name or its type already says it. `MARK:` lines, "Called at launch", a doc comment that repeats the property name. | Delete. |
| Stale | It is wrong now: names a file, flag, behaviour, path or version the code no longer has. Check with `grep` before calling it stale. | Delete. If the wrong claim is about something users rely on, mention it in the PR. |
| Excuse | It explains away a hack: a sleep or retry to win a race, a flag that suppresses a side effect, a magic number "or it collapses", a feature knowingly left out, "until X ships", a global reached around the API, "always true". | Delete, and file an issue. |
| Decision Record | A non-obvious *why* that someone would undo by accident: a platform quirk, a security rule and its order, a product choice, a constraint from a licence or spec. | Delete, and add it to an ADR. |

When a block is both (a why that hides a hack), it is an Excuse: the issue fixes the hack and its Problem section keeps the why.

Keep a ledger row per block: `file:line | category | target ADR/issue | comment text`.

## 3. Decision records → ADRs

Read the existing ADR list in the audit index first and add to the ADR whose topic fits (append to its "Recorded decisions" list, update Decision/Consequences if the decision changed). Only start a new ADR for a new topic. A new ADR uses the next number and this shape:

```markdown
---
type: note
project: "[[my-spotlight]]"
summary: "ADR-NNN: <title>"
created: <today>
status: accepted
related: ["[[my-spotlight--comment-audit]]"]
tags: [note, adr, topic/product]
---
# ADR-NNN: <title>

## Context
## Decision
## Consequences
## Recorded decisions
- `<file>:<line>` (as of <branch> @ <short sha>): <comment text without the comment markers>
```

## 4. Excuses → issues

One issue per hack, next free number, shape:

```markdown
---
type: issue
project: "[[my-spotlight]]"
summary: "<what is wrong>"
status: open
priority: p1 | p2 | p3
created: <today>
related: ["[[my-spotlight--comment-audit]]"]
tags: [issue, tech-debt]
---
# <title>
**Where:** `<file>:<line>`
**The comment that excused it** (deleted):
> <comment>
## Problem
## Fix
## Done when
```

p1 = security or a promise to the user the code doesn't keep; p2 = wrong behaviour or a race; p3 = fragile but working.

## 5. Delete

Remove the comment lines (and a trailing `// …` after code), plus the blank line a removed block leaves doubled or hanging after `{`. Don't touch anything else: no renames, no refactors in the same change. A name that would replace a tautology is a separate change.

The public SDK (`Sources/SlashlightKit`, `Sources/SlashlightSDK`) doc comments are the extension authors' reference until docs/writing-extensions.md covers them (issue 14). Delete their tautologies and stale lines; move a decision-record doc comment only together with its text landing in those docs.

## 6. Verify and ratchet

```bash
swift build
```

```bash
scripts/test.sh
```

```bash
python3 -I scripts/lint-comments.py --update
```

```bash
python3 -I scripts/lint-comments.py
```

`--update` refuses to raise a count; if it does, a comment was added somewhere: go back to step 2 for that file. Commit `.comment-baseline.json` with the deletions.

## 7. Record

- Add the new rows to "Every comment" in the audit index, and the new ADRs/issues to its lists.
- Append one line to `my-spotlight-log.md`: date, time, how many comments, which ADRs/issues.
- In the reply: counts per category, ADRs touched, issues filed, lines removed (`git diff --shortstat`), and what is left in the baseline.
