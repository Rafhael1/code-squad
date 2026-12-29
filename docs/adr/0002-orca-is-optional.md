# Orca is optional

The roles, tracks and limits never depended on Orca; only starting, messaging and waiting for workers did. Outside Orca, `start.sh` and `send.sh` now run each worker as a background `claude` or `codex` session, resume it for fixes and exit when it reports, which wakes Maestro. Inside Orca they still use Orca workers, so `SKILL.md` describes one flow and `orca.md` holds the differences.

Workers outside Orca have nobody to approve a step, so they run with automatic review (`--permission-mode auto`, `--approve-for-me`) and never with permission checks off. What gets blocked comes back in the report.

Reviewers only read, so approved ones run side by side on the same commit. Engineers write, so they run alone.

## Considered Options

- **The host's own subagents:** less code, but nothing enforces the limits, and model, effort and follow-ups differ by host.
- **Two skills, one per environment:** rejected because the shared rules would drift.
- **One worker at a time, reviewers included:** the old rule. It saved no tokens, only made reviews slower.
