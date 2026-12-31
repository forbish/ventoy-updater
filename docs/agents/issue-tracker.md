# Issue tracker

Use [GitHub Issues](https://github.com/forbish/ventoy-updater/issues) for public work. Check for existing reports first. Follow [SECURITY.md](../../SECURITY.md) for sensitive reports.

**PRs as a request surface: no.**

## Local Markdown

Without a verified tracker, use `.scratch/<feature>/` for tickets, experiments and one-off AI reports. From the Git root, find the local exclude file with `git rev-parse --path-format=absolute --git-path info/exclude`. Add `/.scratch/` there once, preserving existing exclusions. This also works in linked worktrees. Require `git ls-files -- ':(icase,literal).scratch'` to be empty and `git check-ignore -q .scratch/probe` to succeed before writing. Stop on tracked content or conflicting rules.

Keep personal paths out of shared `.gitignore`. Use a narrow local exclusion for an individual report outside scratch. Keep project docs, examples and decisions visible. Ignored files have no Git backup. Keep secrets out of tickets and reports.

Use `.scratch/<feature>/spec.md` and one `issues/NN-slug.md` per ticket starting at 01. Record Status, acceptance examples, checks and blockers. Append discussion under `## Comments`. Read tickets by path or number.

## Finish a handoff

Agree on the owner, scope, checks and stopping point before delegating. Check existing branches, linked worktrees and PRs for equivalent work. Preserve unrelated changes. Verify the staged diff and commit only the intended files on a named branch.

- For local-only work, verify the commit and record its branch and tests. Keep personal settings outside Git and verify them locally.
- For an authorised remote, push the focused branch and open or update its PR. Confirm the target, tested head and checks. Verify merge and deployment separately when requested.
- Respect explicit holds and check push side effects first. If the work is still local or blocked, record the owner, current evidence and retry condition. Never publish scratch material.

The coordinating maintainer verifies the result and updates one tracker entry. A working diff alone remains unfinished. Link equivalent fixes instead of duplicating them.
